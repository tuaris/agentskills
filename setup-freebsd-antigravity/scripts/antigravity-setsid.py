#!/usr/local/bin/python3
"""setsid(1) for Antigravity's connection script on FreeBSD.

The script starts three things through setsid: the login shell (to read its
environment), the language server, and the keeper that watches the server.

Before the server starts, this makes its copy of the server usable on kernels
without the fix for FreeBSD bug 300076. There, the Linuxulator refuses to
register a non-blocking inotify descriptor with epoll, and the server writes
megabytes of "fsnotify error: resource temporarily unavailable" per second.
Clearing IN_NONBLOCK in the server's one inotify_init1() call makes it read the
descriptor in a thread, which works on any kernel. A server that cannot be
changed is not started, because its log would fill the disk.

The login shell and the server also get the host's own PATH back, so that the
agent does not use the helpers in this directory.
"""

import mmap
import os
import shutil
import struct
import sys

HELPER_BIN = os.path.dirname(os.path.abspath(__file__))

EM_X86_64 = 62
SYS_INOTIFY_INIT1 = struct.pack("<I", 294)
# mov eax, IN_CLOEXEC|IN_NONBLOCK and mov eax, IN_CLOEXEC
LOAD_NONBLOCK = b"\xb8" + struct.pack("<I", 0x80800)
LOAD_BLOCKING = b"\xb8" + struct.pack("<I", 0x80000)
CALL = 0xE8
# How far after the flags the call may be, and how much of the callee to search.
CALL_WINDOW = 24
CALLEE_WINDOW = 160


def inotify_calls(image, load):
    """File offsets of `load` followed by a call to inotify_init1()."""
    phoff = struct.unpack_from("<Q", image, 32)[0]
    phnum = struct.unpack_from("<H", image, 56)[0]
    found = []
    for index in range(phnum):
        kind, flags, start, _, _, size = struct.unpack_from(
            "<IIQQQQ", image, phoff + 56 * index
        )
        if kind != 1 or not flags & 1:  # executable PT_LOAD
            continue
        end = start + size
        at = image.find(load, start, end)
        while at >= 0:
            for call in range(at + len(load), min(at + CALL_WINDOW, end - 5)):
                if image[call] != CALL:
                    continue
                callee = call + 5 + struct.unpack_from("<i", image, call + 1)[0]
                if (
                    start <= callee < end
                    and image.find(SYS_INOTIFY_INIT1, callee, callee + CALLEE_WINDOW)
                    >= 0
                ):
                    found.append(at)
                break
            at = image.find(load, at + 1, end)
    return found


def prepare_server(path):
    """Make `path` open inotify in blocking mode. Returns whether it changed."""
    with open(path, "rb") as source:
        with mmap.mmap(source.fileno(), 0, access=mmap.ACCESS_READ) as image:
            if image[:4] != b"\x7fELF" or struct.unpack_from("<H", image, 18)[0] != EM_X86_64:
                raise ValueError("not an x86-64 program")
            sites = inotify_calls(image, LOAD_NONBLOCK)
            if not sites and inotify_calls(image, LOAD_BLOCKING):
                return False
    if len(sites) != 1:
        raise ValueError(f"expected one inotify_init1() call, found {len(sites)}")

    # A new file, renamed into place: a running server keeps the old one.
    temp = f"{path}.freebsd.{os.getpid()}"
    try:
        shutil.copy2(path, temp)
        with open(temp, "r+b") as target:
            target.seek(sites[0])
            target.write(LOAD_BLOCKING)
        os.replace(temp, path)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)
    return True


def main(argv):
    if argv[1:2] == ["--prepare"] and len(argv) == 3:
        print("changed" if prepare_server(argv[2]) else "already changed")
        return 0
    if len(argv) < 2:
        print("usage: setsid program [argument ...]", file=sys.stderr)
        return 1

    command = argv[1:]
    # The keeper reads /proc, so it needs the Linux shell and keeps the helpers.
    keeper = "AGY_KEEPER" in os.environ
    program = os.path.join(HELPER_BIN, "sh") if keeper else shutil.which(command[0])
    if program is None:
        print(f"setsid: {command[0]}: not found", file=sys.stderr)
        return 127

    if os.path.basename(program) == "language_server":
        try:
            if prepare_server(program):
                print("antigravity-remote: changed inotify to blocking mode (FreeBSD bug 300076)")
        except (OSError, ValueError, struct.error) as error:
            print(
                f"antigravity-remote: server not started: cannot work around "
                f"FreeBSD bug 300076: {error}",
                file=sys.stderr,
            )
            return 1

    env = dict(os.environ)
    host_path = env.get("AGY_HOST_PATH")
    if not keeper:
        env.pop("AGY_HOST_PATH", None)
        if host_path and HELPER_BIN in env.get("PATH", "").split(":"):
            env["PATH"] = host_path

    sys.stdout.flush()
    try:
        os.setsid()
    except PermissionError:
        pass  # already leads its process group
    os.execve(program, command, env)


if __name__ == "__main__":
    sys.exit(main(sys.argv))
