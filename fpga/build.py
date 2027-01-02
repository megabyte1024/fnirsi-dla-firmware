# SPDX-License-Identifier: MIT
"""Build FPGA image of DLA-16 or DLA-32 with Pango Design Suite.

usage: python fpga/build.py [--model 16|32] [--pds-bin DIR] [--jobs N]
Result: build-fpga/dla16_fpga.bin, or build-fpga-32/dla32_fpga.bin with --model 32. --pds-bin: folder of PDS programs
(default C:/pango/PDS_2024.2-SP2-EN-ads/bin, or environment variable PDS_BIN). --jobs: most PDS processes run at once
(default and most: physical CPU cores).
"""
import argparse
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

DEFAULT_PDS_BIN = Path("C:/pango/PDS_2024.2-SP2-EN-ads/bin")
TOP_MODULE = "dla_top"
PLACEMENT_SEEDS = (3, 4, 2, None, 7, 6, 8, 5)
TIMING_MET = "All Constraints Met."
TIMING_VIOLATED = "Slack (VIOLATED)"
GRAY_POINTER_BUSES = (("u_fifo/write_gray", "u_fifo/write_gray_sync0"), ("u_fifo/read_gray", "u_fifo/read_gray_sync0"),
                      ("u_queue/write_gray", "u_queue/write_gray_sync0"),
                      ("u_queue/read_gray", "u_queue/read_gray_sync0"))
GRAY_POINTER_SPREAD_LIMIT_PS = 2500
MCU_CLOCK_PERIOD_PS = 8333
MCU_LINE_MARGIN_LIMIT_PS = 2000
MCU_LINES_OUT = tuple(f"hspi_data[{bit}]" for bit in range(32)) + ("hspi_valid_out",)
MCU_LINE_REGISTERS_IN = tuple(f"u_link/bus_q [{bit}]" for bit in range(32)) + ("u_link/valid_q ",)
LONGEST_PIN_PATH_CELLS = 16
INPUT_CLOCKS = ("\\u_fast/ioclk_r1", "\\u_fast/ioclk_r2")
INPUT_CLOCK_PERIOD_PS = 2000
INPUT_GATE_MARGIN_LIMIT_PS = 300
DELAYS_OF_FASTEST_TO_SLOWEST_CHIP_PERCENT = range(65, 101, 5)
PLL_OUTPUT_DELAY_NS = re.compile(r"/CLK_OUT0_WL\s+td\s+(\d+\.\d+)")
ROUTING_UNROUTED_LIMIT = 100
ROUTING_CHECK_SECONDS = 30
STALLED_SEEDS_TO_GIVE_UP = 4
UNROUTED_2022 = r"Unrouted nets (\d+) at the end of iteration (\d+)\."
UNROUTED_2024 = r"Unrouted (?:general )?nets at iteration (\d+) \([^)\n]*\): (\d+)(?=[(\n])"
UNROUTED = re.compile(f"{UNROUTED_2022}|{UNROUTED_2024}")
FLOP = re.compile(r"V_FFSYN\b[^\n]*\n(?:[^\n]*\n)*?\s*\\(\S+)\s*\(\s*\n((?:\s*\.[A-Z]+ \([^\n]*\n)+)")
FLOP_PIN = re.compile(r"\.([A-Z]+) \((.*?)\s*\)\s*[,)]")
PASS_THROUGH = re.compile(r"V_MUX2 \\(\S+)\s*\(\s*\n((?:\s*\.[A-Z0-9]+ \([^\n]*\n)+)")
MCU_PAD_PREFIX = "hspi_"
MCU_CLOCK_OUT = "hspi_clk_out"
MCU_CLOCK_IN = "hspi_clk_in"
ANY_CELL = re.compile(r"\n(?:\(\*[^\n]*?\*\))?    (V_\w+)\s[^;]*?\\(\S+)\s+\(\s*\n((?:\s*\.\w+ \([^\n]*\n)+)")
ANY_CELL_PIN = re.compile(r"\.(\w+) \((.*?)\s*\)\s*[,)]")
ANY_CELL_DELAY = re.compile(r"\( ((?:PORT|IOPATH) \S+(?: \S+)?) \((\d+)\) \((\d+)\) \)")
PASS_THROUGH_PIN = re.compile(r"\.([A-Z0-9]+) \((.*?)\s*\)\s*[,)]")


@dataclass(frozen=True)
class Model:
    name: str
    out: str
    compile_options: str = ""
    routing_iterations: int = 200


MODELS = {16: Model("dla16", "build-fpga"),
          32: Model("dla32", "build-fpga-32", " -defined_parameters {CHANNELS 32}", 400)}


def pass_throughs_by_select(sim_text: str):
    by_select = {}
    for match in PASS_THROUGH.finditer(sim_text):
        pins = dict(PASS_THROUGH_PIN.findall(match.group(2)))
        by_select.setdefault(pins.get("SEL", ""), []).append((match.group(1), pins.get("Z", "")))
    return by_select


def flops_by_pin(sim_text: str):
    by_output, by_input = {}, {}
    for match in FLOP.finditer(sim_text):
        pins = dict(FLOP_PIN.findall(match.group(2)))
        by_output[pins.get("Q", "")] = (match.group(1), pins)
        by_input.setdefault(pins.get("D", ""), []).append((match.group(1), pins))
    return by_output, by_input


def netlist_name(sdf_name: str) -> str:
    return re.sub(r"\\(.)", r"\1", sdf_name)


def sdf_delays(sdf_text: str):
    cells = {}
    for body in sdf_text.split("( CELL")[1:]:
        instance = re.search(r"\( INSTANCE (\S+) \)", body)
        if instance is None:
            continue
        ports = {port: int(delay) for port, delay in re.findall(r"PORT (\w+) \((\d+)\)", body)}
        clock_to_output = re.search(r"IOPATH CK Q \((\d+)\)", body)
        select_to_output = re.search(r"IOPATH SEL Z \((\d+)\)", body)
        if select_to_output:
            ports["SEL to Z"] = int(select_to_output.group(1))
        cells[netlist_name(instance.group(1))] = (ports, int(clock_to_output.group(1)) if clock_to_output else 0)
    return cells


def sync_flops_reached(net: str, sync_bus: str, by_input: dict, pass_throughs: dict, cells: dict):
    reached = [(name, 0) for name, pins in by_input.get(net, []) if pins.get("Q", "").startswith(f"\\{sync_bus} ")]
    for mux, output in pass_throughs.get(net, []):
        if mux not in cells or "SEL" not in cells[mux][0] or "SEL to Z" not in cells[mux][0]:
            continue
        through = cells[mux][0]["SEL"] + cells[mux][0]["SEL to Z"]
        reached += [(name, through) for name, pins in by_input.get(output, [])
                    if pins.get("Q", "").startswith(f"\\{sync_bus} ")]
    return reached


def gray_pointer_spreads(sim_text: str, sdf_text: str) -> dict:
    by_output, by_input = flops_by_pin(sim_text)
    pass_throughs = pass_throughs_by_select(sim_text)
    cells = sdf_delays(sdf_text)
    spreads = {}
    for source_bus, sync_bus in GRAY_POINTER_BUSES:
        arrivals = []
        bit = 0
        while f"\\{source_bus} [{bit}]" in by_output:
            net = f"\\{source_bus} [{bit}]"
            source, _ = by_output[net]
            syncs = sync_flops_reached(net, sync_bus, by_input, pass_throughs, cells)
            if len(syncs) != 1 or source not in cells or syncs[0][0] not in cells:
                raise ValueError("routed design cannot be checked; no image written")
            source_ports, clock_to_output = cells[source]
            sync, through = syncs[0]
            sync_ports, _ = cells[sync]
            arrivals.append(source_ports["CK"] + clock_to_output + through + sync_ports["D"] - sync_ports["CK"])
            bit += 1
        if len(arrivals) < 2:
            raise ValueError("routed design cannot be checked; no image written")
        spreads[source_bus] = max(arrivals) - min(arrivals)
    return spreads


def gray_pointers_safe(sim_text: str, sdf_text: str) -> bool:
    return max(gray_pointer_spreads(sim_text, sdf_text).values()) <= GRAY_POINTER_SPREAD_LIMIT_PS


def cells_by_output(sim_text: str) -> dict:
    by_output, constants, selectors = {}, set(), []
    for match in ANY_CELL.finditer(sim_text):
        pins = {pin: net.strip() for pin, net in ANY_CELL_PIN.findall(match.group(3))}
        if match.group(1) == "V_LUT5" and not any(net for pin, net in pins.items() if pin != "Y"):
            constants.add(pins.get("Y"))
        if match.group(1) == "V_MUX2":
            selectors.append(pins)
        for output in ("O", "Z", "Q", "DO", "CLKOUT", "CLK_USCM", "CLKOUT0"):
            if output in pins:
                by_output[pins[output]] = (match.group(1), match.group(2), pins, output)
    for pins in selectors:
        if pins.get("I0") in constants and pins.get("I1") in constants:
            del pins["I0"], pins["I1"]
    return by_output


def delays_by_cell(sdf_text: str) -> dict:
    cells = {}
    for body in sdf_text.split("( CELL")[1:]:
        instance = re.search(r"\( INSTANCE (\S+) \)", body)
        if instance is not None:
            cells[netlist_name(instance.group(1))] = {
                pins: (int(rise), int(fall)) for pins, rise, fall in ANY_CELL_DELAY.findall(body)}
    return cells


def delay_back_to_start(net: str, by_output: dict, delays: dict) -> tuple:
    least = most = 0
    for cells_passed in range(LONGEST_PIN_PATH_CELLS):
        if (net not in by_output or by_output[net][0].startswith("V_PLL") or
                cells_passed > 0 and net.startswith(MCU_PAD_PREFIX)):
            return net, least, most
        kind, instance, pins, output = by_output[net]
        launching = {"V_FFSYN": "CK", "V_OSERDES": "RCLK"}.get(kind)
        entry = launching or next((pin for pin in ("I", "I0", "CLK0", "CLK_A", "CLK1", "CLK_B", "SEL") if pins.get(pin)), None)
        if entry is None:
            break
        for part in (f"PORT {entry}", f"IOPATH {entry} {output}"):
            edges = delays.get(instance, {}).get(part, (0, 0))
            least, most = least + min(edges), most + max(edges)
        if launching:
            return pins[launching], least, most
        net = pins[entry]
    raise ValueError("routed design cannot be checked; no image written")


def mcu_line_margins(sim_text: str, sdf_text: str) -> dict:
    by_output, delays = cells_by_output(sim_text), delays_by_cell(sdf_text)
    registers = {f"\\{name}".strip(): by_output.get(f"\\{name}".strip()) for name in MCU_LINE_REGISTERS_IN}
    if any(pad not in by_output for pad in MCU_LINES_OUT + (MCU_CLOCK_OUT,)) or None in registers.values():
        raise ValueError("routed design cannot be checked; no image written")
    half = MCU_CLOCK_PERIOD_PS // 2
    clock, clock_least, clock_most = delay_back_to_start(MCU_CLOCK_OUT, by_output, delays)
    lines = []
    for pad in MCU_LINES_OUT:
        line_clock, least, most = delay_back_to_start(pad, by_output, delays)
        if line_clock != clock:
            raise ValueError("routed design cannot be checked; no image written")
        lines.append((least, most))
    before_in, after_in = [], []
    for _, instance, pins, _ in registers.values():
        data_pad, data_least, data_most = delay_back_to_start(pins["D"], by_output, delays)
        clock_pad, insertion_least, insertion_most = delay_back_to_start(pins["CK"], by_output, delays)
        if clock_pad != MCU_CLOCK_IN or not data_pad.startswith(MCU_PAD_PREFIX):
            raise ValueError("routed design cannot be checked; no image written")
        data_port, clock_port = delays[instance]["PORT D"], delays[instance]["PORT CK"]
        before = insertion_least + min(clock_port) - data_most - max(data_port)
        before_in.append(before)
        after_in.append(MCU_CLOCK_PERIOD_PS - (insertion_most + max(clock_port) - data_least - min(data_port)))
    return {"to MCU before clock": half + clock_least - max(most for _, most in lines),
            "to MCU after clock": half + min(least for least, _ in lines) - clock_most,
            "from MCU before clock": min(before_in), "from MCU after clock": min(after_in)}


def mcu_lines_safe(sim_text: str, sdf_text: str) -> bool:
    return min(mcu_line_margins(sim_text, sdf_text).values()) >= MCU_LINE_MARGIN_LIMIT_PS


def delay_from_pll(net: str, by_output: dict, delays: dict) -> tuple:
    start, least, most = delay_back_to_start(net, by_output, delays)
    if start == net:
        return net, 0, 0
    pll_output, least_before, most_before = delay_from_pll(start, by_output, delays)
    return pll_output, least_before + least, most_before + most


def input_gate_opening(sim_text: str, sdf_text: str, report_text: str) -> tuple:
    by_output, delays = cells_by_output(sim_text), delays_by_cell(sdf_text)
    pll_delays = [round(1000 * float(ns)) for ns in PLL_OUTPUT_DELAY_NS.findall(report_text)]
    if not pll_delays or any(clock not in by_output for clock in INPUT_CLOCKS):
        raise ValueError("routed design cannot be checked; no image written")
    open_after_clock, starts = [], set()
    for clock in INPUT_CLOCKS:
        _, gate, gate_pins, _ = by_output[clock]
        opens_from, opens_least, opens_most = delay_from_pll(gate_pins["DI"], by_output, delays)
        pll_kind, pll, pll_pins, _ = by_output.get(gate_pins["CLKIN"], ("", "", {}, ""))
        if not pll_kind.startswith("V_PLL"):
            raise ValueError("routed design cannot be checked; no image written")
        clock_from, clock_least, clock_most = delay_from_pll(pll_pins["CLKIN1"], by_output, delays)
        starts |= {opens_from, clock_from}
        opens_least, opens_most = opens_least + min(delays[gate]["PORT DI"]), opens_most + max(delays[gate]["PORT DI"])
        for port in (delays[pll]["PORT CLKIN1"], delays[gate]["PORT CLKIN"]):
            clock_least, clock_most = clock_least + min(port), clock_most + max(port)
        open_after_clock.append((opens_least - clock_most - max(pll_delays), opens_most - clock_least - max(pll_delays)))
    if len(starts) != 1:
        raise ValueError("routed design cannot be checked; no image written")
    clocks_apart, margin = 0, INPUT_CLOCK_PERIOD_PS
    for percent in DELAYS_OF_FASTEST_TO_SLOWEST_CHIP_PERCENT:
        after_falling_edge = [divmod(ps * percent // 100 + INPUT_CLOCK_PERIOD_PS // 2, INPUT_CLOCK_PERIOD_PS)
                              for bank in open_after_clock for ps in bank]
        edges = [edge for edge, _ in after_falling_edge]
        clocks_apart = max(clocks_apart, max(edges) - min(edges))
        margin = min([margin] + [min(ps, INPUT_CLOCK_PERIOD_PS - ps) for _, ps in after_falling_edge])
    return clocks_apart, margin


def input_banks_start_together(sim_text: str, sdf_text: str, report_text: str) -> bool:
    clocks_apart, margin = input_gate_opening(sim_text, sdf_text, report_text)
    return clocks_apart == 0 and margin >= INPUT_GATE_MARGIN_LIMIT_PS


def design_id(top_text: str, model: Model) -> str:
    name = f"DESIGN_ID_{model.name.upper()}"
    match = re.search(rf"localparam\s+\[15:0\]\s+{name}\s*=\s*16'd([0-9]{{5}})\s*;", top_text)
    if match is None:
        raise ValueError(f"no {name} in fpga/rtl/dla_top.v")
    return match.group(1)


def marked_image(bitstream: bytes, top_text: str, model: Model) -> bytes:
    mark = f"megabyte {model.name.upper()} FPGA design {design_id(top_text, model)}"
    return bitstream + mark.encode("ascii")


def routing_stalled(log_text: str, iteration_limit: int) -> bool:
    last = None
    for last in UNROUTED.finditer(log_text):
        pass
    if last is None:
        return False
    nets_2022, iteration_2022, iteration_2024, nets_2024 = last.groups()
    return (int(iteration_2022 or iteration_2024) >= iteration_limit
            and int(nets_2022 or nets_2024) > ROUTING_UNROUTED_LIMIT)


def timing_met(report_text: str) -> bool:
    return TIMING_VIOLATED not in report_text and TIMING_MET in report_text


class BuildFailed(Exception):
    pass


class RoutingStalled(Exception):
    pass


def first_seed_meeting_timing(try_seed, parallel: int = 1, stop_seeds=None):
    stalled = []
    for start in range(0, len(PLACEMENT_SEEDS), parallel):
        batch = PLACEMENT_SEEDS[start:start + parallel]
        pool = concurrent.futures.ThreadPoolExecutor(max_workers=len(batch))
        futures = {seed: pool.submit(try_seed, seed) for seed in batch}
        try:
            for seed in batch:
                outcome = futures[seed].result()
                if outcome == "routing stalled":
                    stalled.append(seed)
                if outcome == "build failed":
                    raise BuildFailed(seed)
                if outcome == "timing met":
                    return True, seed
            if len(stalled) >= STALLED_SEEDS_TO_GIVE_UP:
                raise RoutingStalled(stalled)
        finally:
            running = [seed for seed in batch if not futures[seed].done()]
            if running and stop_seeds is not None:
                stop_seeds(running)
            pool.shutdown(wait=True)
    return False, None


def kept_timing_report(out: Path, model: Model) -> Path:
    return out / f"{model.name}_fpga.rtr"


def seed_work(out: Path, seed: int | None) -> Path:
    return out / f"work-seed-{seed or 'default'}"


def build_jobs(requested: int | None, physical_cores: int) -> int:
    return max(1, min(requested if requested is not None else physical_cores, physical_cores))


def physical_cores(repo: Path) -> int:
    result = subprocess.run(["cmake", "-P", str(repo / "cmake" / "BitoscopeBuildJobs.cmake")],
                            capture_output=True, text=True)
    output = (result.stdout + result.stderr).strip()
    if result.returncode != 0 or not output or not output.split()[-1].isdigit():
        raise RuntimeError(f"cmake -P BitoscopeBuildJobs.cmake failed: {output}")
    return int(output.split()[-1])


def build_script(fpga: Path, model: Model, seed: int | None = None) -> str:
    designs = "".join(f'add_design "{path.as_posix()}"\n' for path in sorted((fpga / "rtl").glob("*.v")))
    placement = "pnr -mode performance -plc_decongestion 4 -dc_duplication TRUE" + ("" if seed is None else f" -gplace_seed {seed}") + "\n"
    return (f'{designs}add_constraint "{(fpga / "constraints" / f"{model.name}.fdc").as_posix()}"\n'
            "set_arch -family Logos -device PGL22G -speedgrade -6 -package MBG324\n"
            f"compile -top_module {TOP_MODULE}{model.compile_options}\n"
            "synthesize -ads -fanout_guide 200\n"
            "dev_map\n"
            f"{placement}"
            "report_timing\n"
            "gen_netlist\n"
            "gen_bit_stream -create_bin_file -unused_io_status UNUSED\n")


BUILT = "built {image} ({size} bytes)"
TIMING_NOT_MET = "timing not met; no image written, see {out}"
DOES_NOT_FIT = "design does not fit FPGA's wiring; no image written, see {out}"
BUILD_FAILED = "build failed, see {log}"
USER_MESSAGES = (BUILT, TIMING_NOT_MET, DOES_NOT_FIT, BUILD_FAILED)


def seed_runner(fpga: Path, model: Model, out: Path, pds_bin: Path):
    processes = {}
    stopped = set()

    def try_seed(seed):
        work = seed_work(out, seed)
        script = work.parent / f"{work.name}.tcl"
        log = work.parent / f"{work.name}.log"
        image = work / "generate_bitstream" / f"{TOP_MODULE}.bin"
        report = work / "report_timing" / f"{TOP_MODULE}.rtr"
        shutil.rmtree(work, ignore_errors=True)
        work.mkdir(parents=True)
        script.write_text(build_script(fpga, model, seed), newline="\n")
        if seed in stopped:
            return "build failed"
        with log.open("w") as output:
            process = subprocess.Popen([str(pds_bin / "pds_shell.exe"), "-file", str(script), "-work_dir",
                                        str(work), "-project_name", model.name], cwd=work, stdout=output,
                                       stderr=subprocess.STDOUT)
            processes[seed] = process
            while True:
                try:
                    returncode = process.wait(timeout=ROUTING_CHECK_SECONDS)
                    break
                except subprocess.TimeoutExpired:
                    if routing_stalled(log.read_text(errors="replace"), model.routing_iterations):
                        subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"], capture_output=True)
                        process.wait()
                        return "routing stalled"
        if returncode != 0 or not image.is_file():
            return "build failed"
        report_text = report.read_text(errors="replace") if report.is_file() else ""
        if not timing_met(report_text):
            return "timing missed"
        netlist = work / "generate_netlist"
        sim_text = (netlist / f"{TOP_MODULE}_sim.v").read_text(encoding="latin-1")
        sdf_text = (netlist / f"{TOP_MODULE}_sta.sdf").read_text(encoding="latin-1")
        try:
            if (not gray_pointers_safe(sim_text, sdf_text) or not mcu_lines_safe(sim_text, sdf_text) or
                    not input_banks_start_together(sim_text, sdf_text, report_text)):
                return "timing missed"
        except ValueError:
            return "timing missed"
        return "timing met"

    def stop_seeds(seeds):
        stopped.update(seeds)
        for seed in seeds:
            if seed in processes and processes[seed].poll() is None:
                subprocess.run(["taskkill", "/PID", str(processes[seed].pid), "/T", "/F"], capture_output=True)

    return try_seed, stop_seeds


def clear_image(out: Path, model: Model) -> None:
    (out / f"{model.name}_fpga.bin").unlink(missing_ok=True)
    kept_timing_report(out, model).unlink(missing_ok=True)


def write_image(fpga: Path, model: Model, out: Path, seed: int | None) -> int:
    image = seed_work(out, seed) / "generate_bitstream" / f"{TOP_MODULE}.bin"
    marked = marked_image(image.read_bytes(), (fpga / "rtl" / f"{TOP_MODULE}.v").read_text(), model)
    shutil.copyfile(seed_work(out, seed) / "report_timing" / f"{TOP_MODULE}.rtr", kept_timing_report(out, model))
    (out / f"{model.name}_fpga.bin").write_bytes(marked)
    return len(marked)


def main() -> int:
    parser = argparse.ArgumentParser(description="Build FPGA image of DLA-16 or DLA-32")
    parser.add_argument("--model", type=int, choices=sorted(MODELS), default=16, help="channel count of analyzer")
    parser.add_argument("--pds-bin", type=Path, default=Path(os.environ.get("PDS_BIN", DEFAULT_PDS_BIN)))
    parser.add_argument("--jobs", type=int, help="most PDS processes run at once (default and most: physical CPU cores)")
    args = parser.parse_args()
    fpga = Path(__file__).resolve().parent
    model = MODELS[args.model]
    out = fpga.parent / model.out
    try_seed, stop_seeds = seed_runner(fpga, model, out, args.pds_bin)
    clear_image(out, model)
    try:
        met, seed = first_seed_meeting_timing(try_seed, build_jobs(args.jobs, physical_cores(fpga.parent)), stop_seeds)
    except RoutingStalled:
        print(DOES_NOT_FIT.format(out=out))
        return 1
    except BuildFailed as failed:
        print(BUILD_FAILED.format(log=f"{seed_work(out, failed.args[0])}.log"))
        return 1
    if not met:
        print(TIMING_NOT_MET.format(out=out))
        return 1
    size = write_image(fpga, model, out, seed)
    print(BUILT.format(image=out / f"{model.name}_fpga.bin", size=size))
    return 0


if __name__ == "__main__":
    sys.exit(main())
