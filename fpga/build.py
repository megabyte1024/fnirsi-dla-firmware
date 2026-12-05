# SPDX-License-Identifier: MIT
"""Build FPGA image of DLA-16 with Pango Design Suite.

usage: python fpga/build.py [--pds-bin DIR] [--jobs N] [--all-seeds]
Result: build-fpga/dla16_fpga.bin: the bitstream, then the text "megabyte DLA16 FPGA design XXXX" (XXXX: DESIGN_ID
of rtl/dla16_top.v). The FPGA stops reading at the bitstream's end; install tools find the text and know the image.
A placement counts only if timing is met and the bits of every gray-coded FIFO pointer reach their first sync flop
within 2.5 ns of each other (half the 200 MHz period), measured in the routed netlist's delays; else the next seed.
Seeds are placed N at a time, each in its own PDS process and folder (build-fpga/work-seed-*); N defaults to, and is
at most, the number of physical CPU cores; the first seed in order that counts gives the image, and its timing
report is kept beside it as build-fpga/dla16_fpga.rtr. --all-seeds places every seed and prints each one's worst
slack per clock and its failing paths (to judge a design's timing margin, not only to get one image).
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
PLACEMENT_SEEDS = (None, 2, 3, 4, 5, 6, 7, 8)
TIMING_MET = "All Constraints Met."
TIMING_VIOLATED = "Slack (VIOLATED)"
GRAY_POINTER_BUSES = (("u_fifo/write_gray", "u_fifo/write_gray_sync0"), ("u_fifo/read_gray", "u_fifo/read_gray_sync0"),
                      ("u_queue/write_gray", "u_queue/write_gray_sync0"),
                      ("u_queue/read_gray", "u_queue/read_gray_sync0"))
GRAY_POINTER_SPREAD_LIMIT_PS = 2500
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
                raise ValueError(f"{net}: no single sync flop with delays")
            source_ports, clock_to_output = cells[source]
            sync, through = syncs[0]
            sync_ports, _ = cells[sync]
            arrivals.append(source_ports["CK"] + clock_to_output + through + sync_ports["D"] - sync_ports["CK"])
            bit += 1
        if len(arrivals) < 2:
            raise ValueError(f"gray pointer {source_bus} not found in routed netlist")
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


def timing_met(report_text: str) -> bool:
    return TIMING_VIOLATED not in report_text and TIMING_MET in report_text


def setup_summary(report_text: str) -> dict:
    section = report_text.split("Setup Summary(Slow Corner):", 1)[-1].split("====", 1)[0]
    rows = re.findall(r"^\s*(\S+)\s+(\S+)\s+(-?\d+\.\d+)\s+(-?\d+\.\d+)\s+(\d+)\s+(\d+)\s*$", section, re.M)
    return {launch: (float(wns), int(failing)) for launch, capture, wns, _, failing, _ in rows if launch == capture}


def failing_path_groups(report_text: str) -> list:
    paths = re.findall(r"Slack \(VIOLATED\)\s+(-[\d.]+).*?Startpoint\s*:\s*(\S+).*?Endpoint\s*:\s*(\S+)"
                       r".*?Path Group\s*:\s*(\S+)", report_text, re.S)
    groups = {}
    for slack, start, end, clock in paths:
        key = (clock, re.sub(r"\[\d+\]", "[]", start.split("/")[0]),
               re.sub(r"\[\d+\]", "[]", "/".join(end.split("/")[:2])))
        worst, count = groups.get(key, (0.0, 0))
        groups[key] = (min(worst, float(slack)), count + 1)
    return sorted(((worst, count, *key) for key, (worst, count) in groups.items()), key=lambda group: group[0])


def all_seed_outcomes(try_seed, parallel: int = 1) -> dict:
    with concurrent.futures.ThreadPoolExecutor(max_workers=parallel) as pool:
        futures = {seed: pool.submit(try_seed, seed) for seed in PLACEMENT_SEEDS}
        return {seed: futures[seed].result() for seed in PLACEMENT_SEEDS}


def seed_with_most_slack(summaries: dict) -> int | None:
    return max(summaries, key=lambda seed: min((wns for wns, _ in summaries[seed].values()), default=float("-inf")))


class BuildFailed(Exception):
    pass


def first_seed_meeting_timing(try_seed, parallel: int = 1, stop_seeds=None):
    for start in range(0, len(PLACEMENT_SEEDS), parallel):
        batch = PLACEMENT_SEEDS[start:start + parallel]
        pool = concurrent.futures.ThreadPoolExecutor(max_workers=len(batch))
        futures = {seed: pool.submit(try_seed, seed) for seed in batch}
        try:
            for seed in batch:
                outcome = futures[seed].result()
                if outcome == "build failed":
                    raise BuildFailed(seed)
                if outcome == "timing met":
                    return True, seed
                print(f"timing not met with placement seed {seed or 'default'}")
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
    placement = "pnr\n" if seed is None else f"pnr -gplace_seed {seed}\n"
    return (f'{designs}add_constraint "{(fpga / "constraints" / "dla16.fdc").as_posix()}"\n'
            "set_arch -family Logos -device PGL22G -speedgrade -6 -package MBG324\n"
            f"compile -top_module {TOP_MODULE}\n"
            "synthesize -ads\n"
            "dev_map\n"
            f"{placement}"
            "report_timing\n"
            "gen_netlist\n"
            "gen_bit_stream -create_bin_file -unused_io_status UNUSED\n")


def main() -> int:
    parser = argparse.ArgumentParser(description="Build FPGA image of DLA-16")
    parser.add_argument("--pds-bin", type=Path, default=Path(os.environ.get("PDS_BIN", DEFAULT_PDS_BIN)))
    parser.add_argument("--jobs", type=int, help="seeds placed at once (default and most: physical CPU cores)")
    parser.add_argument("--all-seeds", action="store_true",
                        help="place every seed and print each one's timing (survey); image from seed with most slack")
    args = parser.parse_args()
    fpga = Path(__file__).resolve().parent
    out = fpga.parent / "build-fpga"
    jobs = build_jobs(args.jobs, physical_cores(fpga.parent))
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
            process = subprocess.Popen([str(args.pds_bin / "pds_shell.exe"), "-file", str(script), "-work_dir",
                                        str(work), "-project_name", "dla16"], cwd=work, stdout=output,
                                       stderr=subprocess.STDOUT)
            processes[seed] = process
            returncode = process.wait()
        if returncode != 0 or not image.is_file():
            return "build failed"
        if not report.is_file() or not timing_met(report.read_text(errors="replace")):
            return "timing missed"
        netlist = work / "generate_netlist"
        spreads = gray_pointer_spreads((netlist / f"{TOP_MODULE}_sim.v").read_text(encoding="latin-1"),
                                       (netlist / f"{TOP_MODULE}_sta.sdf").read_text(encoding="latin-1"))
        print(f"seed {seed or 'default'} gray pointer bit spread: "
              + ", ".join(f"{bus} {ps} ps" for bus, ps in spreads.items()))
        if max(spreads.values()) > GRAY_POINTER_SPREAD_LIMIT_PS:
            return "timing missed"
        return "timing met"

    def stop_seeds(seeds):
        stopped.update(seeds)
        for seed in seeds:
            if seed in processes and processes[seed].poll() is None:
                subprocess.run(["taskkill", "/PID", str(processes[seed].pid), "/T", "/F"], capture_output=True)
        print("stopped placement seeds no longer needed: " + ", ".join(str(seed or "default") for seed in seeds))

    (out / "dla16_fpga.bin").unlink(missing_ok=True)
    kept_timing_report(out).unlink(missing_ok=True)
    try:
        if args.all_seeds:
            outcomes = all_seed_outcomes(try_seed, jobs)
            summaries = {}
            for each, outcome in outcomes.items():
                report = seed_work(out, each) / "report_timing" / f"{TOP_MODULE}.rtr"
                text = report.read_text(errors="replace") if report.is_file() else ""
                summary = setup_summary(text)
                if outcome == "timing met":
                    summaries[each] = summary
                print(f"seed {each or 'default'}: {outcome}; worst setup slack per clock: "
                      + ", ".join(f"{clock} {wns:+.3f} ns ({failing} failing)"
                                  for clock, (wns, failing) in summary.items()))
                for worst, count, clock, start, end in failing_path_groups(text):
                    print(f"    {worst:+.3f} ns x{count} {clock}: {start} -> {end}")
            print(f"{len(summaries)} of {len(outcomes)} placement seeds count")
            met, seed = bool(summaries), (seed_with_most_slack(summaries) if summaries else None)
        else:
            met, seed = first_seed_meeting_timing(try_seed, jobs, stop_seeds)
    except BuildFailed as failed:
        print(f"build failed, see {seed_work(out, failed.args[0])}.log")
        return 1
    if not met:
        print(f"timing not met with any of {len(PLACEMENT_SEEDS)} placement seeds; no image written, see {out}")
        return 1
    image = seed_work(out, seed) / "generate_bitstream" / f"{TOP_MODULE}.bin"
    marked = marked_image(image.read_bytes(), (fpga / "rtl" / f"{TOP_MODULE}.v").read_text())
    shutil.copyfile(seed_work(out, seed) / "report_timing" / f"{TOP_MODULE}.rtr", kept_timing_report(out))
    (out / "dla16_fpga.bin").write_bytes(marked)
    print(f"built {out / 'dla16_fpga.bin'} ({len(marked)} bytes, timing met with placement seed {seed or 'default'})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
