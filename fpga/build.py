# SPDX-License-Identifier: MIT
"""Build FPGA image of DLA-16 with Pango Design Suite.

usage: python fpga/build.py [--pds-bin DIR] [--jobs N]
Result: build-fpga/dla16_fpga.bin. --pds-bin: folder of PDS programs (default C:/pango/PDS_2022.2-SP3/bin, or
environment variable PDS_BIN). --jobs: most PDS processes run at once (default and most: physical CPU cores).
"""
import argparse
import concurrent.futures
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

DEFAULT_PDS_BIN = Path("C:/pango/PDS_2022.2-SP3/bin")
TOP_MODULE = "dla16_top"
IMAGE_MARK = b"megabyte DLA16 FPGA"
PLACEMENT_SEEDS = (5, 2, 3, 4, None, 6, 7, 8)
TIMING_MET = "All Constraints Met."
TIMING_VIOLATED = "Slack (VIOLATED)"
GRAY_POINTER_BUSES = (("u_fifo/write_gray", "u_fifo/write_gray_sync0"), ("u_fifo/read_gray", "u_fifo/read_gray_sync0"),
                      ("u_queue/write_gray", "u_queue/write_gray_sync0"),
                      ("u_queue/read_gray", "u_queue/read_gray_sync0"))
GRAY_POINTER_SPREAD_LIMIT_PS = 2500
ROUTING_ITERATION_LIMIT = 200
ROUTING_UNROUTED_LIMIT = 100
ROUTING_CHECK_SECONDS = 30
STALLED_SEEDS_TO_GIVE_UP = 4
UNROUTED = re.compile(r"Unrouted nets (\d+) at the end of iteration (\d+)\.")
FLOP = re.compile(r"V_FFSYN\b[^\n]*\n(?:[^\n]*\n)*?\s*\\(\S+)\s*\(\s*\n((?:\s*\.[A-Z]+ \([^\n]*\n)+)")
FLOP_PIN = re.compile(r"\.([A-Z]+) \((.*?)\s*\)\s*[,)]")
PASS_THROUGH = re.compile(r"V_MUX2 \\(\S+)\s*\(\s*\n((?:\s*\.[A-Z0-9]+ \([^\n]*\n)+)")
PASS_THROUGH_PIN = re.compile(r"\.([A-Z0-9]+) \((.*?)\s*\)\s*[,)]")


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
        cells[instance.group(1).replace("\\/", "/")] = (ports, int(clock_to_output.group(1)) if clock_to_output else 0)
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


def design_id(top_text: str) -> str:
    match = re.search(r"localparam\s+\[15:0\]\s+DESIGN_ID\s*=\s*16'h([0-9A-Fa-f]{4})\s*;", top_text)
    if match is None:
        raise ValueError("no DESIGN_ID in fpga/rtl/dla16_top.v")
    return match.group(1).upper()


def marked_image(bitstream: bytes, top_text: str) -> bytes:
    return bitstream + IMAGE_MARK + f" design {design_id(top_text)}".encode("ascii")


def routing_stalled(log_text: str) -> bool:
    last = None
    for last in UNROUTED.finditer(log_text):
        pass
    return (last is not None and int(last.group(2)) >= ROUTING_ITERATION_LIMIT
            and int(last.group(1)) > ROUTING_UNROUTED_LIMIT)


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


def kept_timing_report(out: Path) -> Path:
    return out / "dla16_fpga.rtr"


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


def build_script(fpga: Path, seed: int | None = None) -> str:
    designs = "".join(f'add_design "{path.as_posix()}"\n' for path in sorted((fpga / "rtl").glob("*.v")))
    placement = "pnr -mode performance -plc_decongestion 4 -dc_duplication TRUE" + ("" if seed is None else f" -gplace_seed {seed}") + "\n"
    return (f'{designs}add_constraint "{(fpga / "constraints" / "dla16.fdc").as_posix()}"\n'
            "set_arch -family Logos -device PGL22G -speedgrade -6 -package MBG324\n"
            f"compile -top_module {TOP_MODULE}\n"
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


def seed_runner(fpga: Path, out: Path, pds_bin: Path):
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
        script.write_text(build_script(fpga, seed), newline="\n")
        if seed in stopped:
            return "build failed"
        with log.open("w") as output:
            process = subprocess.Popen([str(pds_bin / "pds_shell.exe"), "-file", str(script), "-work_dir",
                                        str(work), "-project_name", "dla16"], cwd=work, stdout=output,
                                       stderr=subprocess.STDOUT)
            processes[seed] = process
            while True:
                try:
                    returncode = process.wait(timeout=ROUTING_CHECK_SECONDS)
                    break
                except subprocess.TimeoutExpired:
                    if routing_stalled(log.read_text(errors="replace")):
                        subprocess.run(["taskkill", "/PID", str(process.pid), "/T", "/F"], capture_output=True)
                        process.wait()
                        return "routing stalled"
        if returncode != 0 or not image.is_file():
            return "build failed"
        if not report.is_file() or not timing_met(report.read_text(errors="replace")):
            return "timing missed"
        netlist = work / "generate_netlist"
        if not gray_pointers_safe((netlist / f"{TOP_MODULE}_sim.v").read_text(encoding="latin-1"),
                                  (netlist / f"{TOP_MODULE}_sta.sdf").read_text(encoding="latin-1")):
            return "timing missed"
        return "timing met"

    def stop_seeds(seeds):
        stopped.update(seeds)
        for seed in seeds:
            if seed in processes and processes[seed].poll() is None:
                subprocess.run(["taskkill", "/PID", str(processes[seed].pid), "/T", "/F"], capture_output=True)

    return try_seed, stop_seeds


def clear_image(out: Path) -> None:
    (out / "dla16_fpga.bin").unlink(missing_ok=True)
    kept_timing_report(out).unlink(missing_ok=True)


def write_image(fpga: Path, out: Path, seed: int | None) -> int:
    image = seed_work(out, seed) / "generate_bitstream" / f"{TOP_MODULE}.bin"
    marked = marked_image(image.read_bytes(), (fpga / "rtl" / f"{TOP_MODULE}.v").read_text())
    shutil.copyfile(seed_work(out, seed) / "report_timing" / f"{TOP_MODULE}.rtr", kept_timing_report(out))
    (out / "dla16_fpga.bin").write_bytes(marked)
    return len(marked)


def main() -> int:
    parser = argparse.ArgumentParser(description="Build FPGA image of DLA-16")
    parser.add_argument("--pds-bin", type=Path, default=Path(os.environ.get("PDS_BIN", DEFAULT_PDS_BIN)))
    parser.add_argument("--jobs", type=int, help="most PDS processes run at once (default and most: physical CPU cores)")
    args = parser.parse_args()
    fpga = Path(__file__).resolve().parent
    out = fpga.parent / "build-fpga"
    try_seed, stop_seeds = seed_runner(fpga, out, args.pds_bin)
    clear_image(out)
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
    size = write_image(fpga, out, seed)
    print(BUILT.format(image=out / "dla16_fpga.bin", size=size))
    return 0


if __name__ == "__main__":
    sys.exit(main())
