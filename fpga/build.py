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
INPUT_CLOCKS = ("\\u_fast/ioclk_r1", "\\u_fast/ioclk_r2")
INPUT_BANK_SKEW_LIMIT_PS = 100
ROUTING_UNROUTED_LIMIT = 100
ROUTING_CHECK_SECONDS = 30
STALLED_SEEDS_TO_GIVE_UP = 4
UNROUTED_2022 = r"Unrouted nets (\d+) at the end of iteration (\d+)\."
UNROUTED_2024 = r"Unrouted (?:general )?nets at iteration (\d+) \([^)\n]*\): (\d+)(?=[(\n])"
UNROUTED = re.compile(f"{UNROUTED_2022}|{UNROUTED_2024}")
ANY_CELL = re.compile(r"\n(?:\(\*[^\n]*?\*\))?    (V_\w+)\s[^;]*?\\(\S+)\s+\(\s*\n((?:\s*\.\w+ \([^\n]*\n)+)")
ANY_CELL_PIN = re.compile(r"\.(\w+) \((.*?)\s*\)\s*[,)]")
ANY_CELL_DELAY = re.compile(r"\( ((?:PORT|IOPATH) \S+(?: \S+)?) \((\d+)\) \((\d+)\) \)")
BLOCKS_IN_ONE_SITE = ("DDRC", "DDRPHY")
BLOCK_PIN = re.compile(r"^\s*\.(\w+) \((.*?)\)(?:,|\);)$", re.MULTILINE)
CONSTANT_NET = re.compile(r"\d+'[bh][0-9A-Fa-fxz]+|_GND\d*|_VCC\d*")
CONSTANT_TABLE = re.compile(r"V_LUT5\s+#\( \.INIT\(32'h(?:0{8}|F{8})\)\)[^;]*?\.Y \((.*?)\s*\),")
TABLE_VALUE = re.compile(r"\.INIT\(32'h([0-9A-Fa-f]{8})\)")


@dataclass(frozen=True)
class Model:
    name: str
    out: str
    compile_options: str = ""
    routing_iterations: int = 200


MODELS = {16: Model("dla16", "build-fpga"),
          32: Model("dla32", "build-fpga-32", " -defined_parameters {CHANNELS 32}", 400)}


def netlist_name(sdf_name: str) -> str:
    return re.sub(r"\\(.)", r"\1", sdf_name)


def delays_by_cell(sdf_text: str) -> dict:
    cells = {}
    for body in sdf_text.split("( CELL")[1:]:
        instance = re.search(r"\( INSTANCE (\S+) \)", body)
        if instance is not None:
            cells[netlist_name(instance.group(1))] = {
                pins: (int(rise), int(fall)) for pins, rise, fall in ANY_CELL_DELAY.findall(body)}
    return cells


def input_bank_clocks(sim_text: str, sdf_text: str) -> tuple:
    buffers, pll_clocks, delays = {}, set(), delays_by_cell(sdf_text)
    for kind, instance, connections in ANY_CELL.findall(sim_text):
        pins = {pin: net.strip() for pin, net in ANY_CELL_PIN.findall(connections)}
        buffers[pins.get("CLKOUT")] = instance, pins.get("CLKIN")
        if kind.startswith("V_PLL"):
            pll_clocks.add(pins.get("CLKOUT0"))
    plls, arrivals = set(), []
    for clock in INPUT_CLOCKS:
        buffer, source = buffers.get(clock, ("", ""))
        steps = [delays.get(buffer, {}).get(part) for part in ("PORT CLKIN", "IOPATH CLKIN CLKOUT")]
        if source not in pll_clocks or None in steps:
            raise ValueError("routed design cannot be checked; no image written")
        plls.add(source)
        arrivals.append(sum(max(step) for step in steps))
    return len(plls), abs(arrivals[0] - arrivals[1])


def input_banks_start_together(sim_text: str, sdf_text: str) -> bool:
    plls, skew = input_bank_clocks(sim_text, sdf_text)
    return plls == 1 and skew <= INPUT_BANK_SKEW_LIMIT_PS


def block_pins(netlist: str, kind: str) -> dict | None:
    start = re.search(rf"^    (?:GTP|V)_{kind}\b", netlist, re.MULTILINE)
    if start is None:
        return None
    end = netlist.index(");\n", start.end()) + 3
    return {pin: [net.strip() for net in nets.strip("{}").split(",")]
            for pin, nets in BLOCK_PIN.findall(netlist[start.end():end])}


def lost_block_pins(synthesized_text: str, sim_text: str) -> list:
    constant_nets = set(CONSTANT_TABLE.findall(sim_text))

    def is_constant(net):
        return net in constant_nets or CONSTANT_NET.fullmatch(net) is not None

    lost = []
    for kind in BLOCKS_IN_ONE_SITE:
        before, after = block_pins(synthesized_text, kind), block_pins(sim_text, kind)
        if (before is None) != (after is None):
            raise ValueError("routed design cannot be checked; no image written")
        for pin, nets in (before or {}).items():
            routed = after.get(pin, [""])
            wired = [not CONSTANT_NET.fullmatch(net) and net != "" for net in nets]
            constant = [is_constant(net) for net in routed]
            if (any(was_wired and now_constant for was_wired, now_constant in zip(wired, constant))
                    if len(wired) == len(constant) else any(wired) and all(constant)):
                lost.append(f"{kind}.{pin}")
    return lost


def open_inputs(sim_text: str) -> list:
    found = []
    for match in ANY_CELL.finditer(sim_text):
        kind, instance, pins = match.group(1), match.group(2), dict(ANY_CELL_PIN.findall(match.group(3)))
        if kind.startswith("V_FF") and pins.get("D") == "":
            found.append(instance)
        value = TABLE_VALUE.search(match.group(0)) if kind in ("V_LUT5", "V_LUT5M") else None
        for number in range(5) if value else ():
            table = int(value.group(1), 16)
            if pins.get(f"I{number}") == "" and any((table >> at ^ table >> (at ^ 1 << number)) & 1 for at in range(32)):
                found.append(instance)
                break
    return found


def lost_signals(synthesized_text: str, sim_text: str) -> list:
    return lost_block_pins(synthesized_text, sim_text) + open_inputs(sim_text)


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


def clocks_without_constraint(constraints_text: str, report_text: str) -> list:
    wanted = re.findall(r"^create(?:_generated)?_clock -name \{(\w+)\}", constraints_text, re.MULTILINE)
    found = set(re.findall(r"^ +(\w+) +[\d.]+ +\{[\d. ]+\} +(?:Declared|Generated)", report_text, re.MULTILINE))
    return [clock for clock in wanted if clock not in found]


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
    constraints = "".join(f'add_constraint "{(fpga / "constraints" / f"{name}.fdc").as_posix()}"\n'
                          for name in ("shared", model.name))
    placement = "pnr -mode performance -plc_decongestion 4 -dc_duplication TRUE" + ("" if seed is None else f" -gplace_seed {seed}") + "\n"
    return (f"{designs}{constraints}"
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
        unconstrained = clocks_without_constraint((fpga / "constraints" / "shared.fdc").read_text(), report_text)
        if unconstrained:
            with log.open("a") as output:
                output.write(f"\nclocks without constraint: {', '.join(unconstrained)}\n")
            return "build failed"
        synthesized_text, sim_text, sdf_text = ((work / name).read_text(encoding="latin-1") for name in (
            f"synthesize/{TOP_MODULE}_syn.vm", f"generate_netlist/{TOP_MODULE}_sim.v", f"generate_netlist/{TOP_MODULE}_sta.sdf"))
        try:
            lost = lost_signals(synthesized_text, sim_text)
            if not input_banks_start_together(sim_text, sdf_text):
                return "timing missed"
        except ValueError:
            return "timing missed"
        if lost:
            with log.open("a") as output:
                output.write(f"\nlost between synthesis and routing: {', '.join(lost)}\n")
            return "build failed"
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
