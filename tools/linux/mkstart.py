#!/usr/bin/env python3
"""Write a tiny Windows program that starts a program with an exact command line.

    mkstart.py [--com-mta] OUT.exe PROGRAM COMMAND_LINE

The program calls CreateProcessW(PROGRAM, COMMAND_LINE, ...) and waits for it.  The command line is
passed exactly as given, WITHOUT the program name in front.  WildStar64.exe needs that: it reads the
first word of its command line as "/auth" (the retail launcher starts it that way), and any other
first word makes it start the 32-bit launcher instead.  Windows' own `start` and Wine's `start`
always put the program name first, so neither can do it.

--com-mta (used on macOS): five seconds after the start, the program also makes one call inside PROGRAM,
CoIncrementMTAUsage, which keeps COM's shared apartment alive there.  WildStar64.exe loads add-on images
on a thread that never starts COM; on Windows the call succeeds anyway, under plain Wine it does not and
the PNG files of add-ons fail to load (black boxes instead of health bars).  It has to be this program
that does it: the game refuses the handles other programs open to it.

No compiler is needed; the program is assembled by hand (about 100 bytes of code, 270 with --com-mta,
x86-64, imports only from KERNEL32.dll).
"""
import struct
import sys

args = sys.argv[1:]
com_mta = args[:1] == ["--com-mta"]
if com_mta:
    args = args[1:]
if len(args) != 3:
    sys.exit(__doc__)
out, program, cmdline = args

SEC_RVA, SEC_SIZE, FILE_ALIGN = 0x1000, 0x1000, 0x200
O_IMPORT, O_ILT, O_IAT, O_NAMES = 0x100, 0x140, 0x160, 0x180
O_APP, O_CMD, O_SI, O_PI = 0x200, 0x400, 0xC00, 0xC80
APP_MAX, CMD_MAX = 0x200, 0x800
names = [b"CreateProcessW", b"WaitForSingleObject", b"ExitProcess"]
if com_mta:  # more code and more imports: the import tables move behind the data
    O_IMPORT, O_ILT, O_IAT, O_NAMES = 0xD00, 0xD40, 0xD80, 0xDC0
    O_COMBASE, O_FUNC = 0xEC0, 0xEE0
    names += [b"LoadLibraryW", b"GetProcAddress", b"VirtualAllocEx", b"CreateRemoteThread"]

sec = bytearray(SEC_SIZE)


def put(off, data):
    sec[off:off + len(data)] = data


def wide(s, limit):
    b = s.encode("utf-16le") + b"\0\0"
    if len(b) > limit:
        sys.exit("string too long: " + s[:40])
    return b


put(O_APP, wide(program, APP_MAX))
put(O_CMD, wide(cmdline, CMD_MAX))
put(O_SI, struct.pack("<I", 0x68))

# imports: hint/name entries then the DLL name
pos = O_NAMES
hn = []
for n in names:
    put(pos, struct.pack("<H", 0) + n + b"\0")
    hn.append(SEC_RVA + pos)
    pos += (2 + len(n) + 1 + 1) & ~1
dll_off = pos
put(dll_off, b"KERNEL32.dll\0")
for i, rva in enumerate(hn):
    put(O_ILT + 8 * i, struct.pack("<Q", rva))
    put(O_IAT + 8 * i, struct.pack("<Q", rva))
put(O_IMPORT, struct.pack("<IIIII", SEC_RVA + O_ILT, 0, 0, SEC_RVA + dll_off, SEC_RVA + O_IAT))

code = bytearray()


def emit(b):
    code.extend(b)


def rel(target):
    # rip-relative displacement from the end of the 4-byte field being written
    return struct.pack("<i", target - (len(code) + 4))


emit(b"\x48\x83\xEC\x58")                       # sub rsp,0x58
emit(b"\x48\x8D\x0D"); emit(rel(O_APP))         # lea rcx,[app]
emit(b"\x48\x8D\x15"); emit(rel(O_CMD))         # lea rdx,[cmd]
emit(b"\x45\x31\xC0")                           # xor r8d,r8d
emit(b"\x45\x31\xC9")                           # xor r9d,r9d
for off in (0x20, 0x28, 0x30, 0x38):
    emit(b"\x48\x83\x64\x24" + bytes([off, 0])) # and qword [rsp+off],0
emit(b"\x48\x8D\x05"); emit(rel(O_SI))          # lea rax,[si]
emit(b"\x48\x89\x44\x24\x40")                   # mov [rsp+0x40],rax
emit(b"\x48\x8D\x05"); emit(rel(O_PI))          # lea rax,[pi]
emit(b"\x48\x89\x44\x24\x48")                   # mov [rsp+0x48],rax
emit(b"\xFF\x15"); emit(rel(O_IAT + 0))         # call [CreateProcessW]

if com_mta:
    skips = []  # jumps to the final wait, filled in once its address is known

    def skip_if(condition):  # 0x84: jz, 0x85: jnz
        emit(bytes([0x0F, condition]))
        skips.append(len(code))
        emit(b"\0\0\0\0")

    def call(number):
        emit(b"\xFF\x15"); emit(rel(O_IAT + 8 * number))

    def rcx_process():
        emit(b"\x48\x8B\x0D"); emit(rel(O_PI))  # mov rcx,[pi.hProcess]

    emit(b"\x85\xC0"); skip_if(0x84)            # test eax,eax: the program did not start
    rcx_process()
    emit(b"\xBA" + struct.pack("<I", 5000))     # mov edx,5000: time to load its libraries
    call(1)                                     # WaitForSingleObject
    emit(b"\x3D" + struct.pack("<I", 0x102)); skip_if(0x85)  # not WAIT_TIMEOUT: it has ended already
    emit(b"\x48\x8D\x0D"); emit(rel(O_COMBASE)) # lea rcx,["combase.dll"]
    call(3)                                     # LoadLibraryW
    emit(b"\x48\x85\xC0"); skip_if(0x84)
    emit(b"\x48\x89\xC1")                       # mov rcx,rax
    emit(b"\x48\x8D\x15"); emit(rel(O_FUNC))    # lea rdx,["CoIncrementMTAUsage"]
    call(4)                                     # GetProcAddress: Windows DLLs sit at one address in both
    emit(b"\x48\x85\xC0"); skip_if(0x84)
    emit(b"\x48\x89\xC3")                       # mov rbx,rax
    rcx_process()
    emit(b"\x31\xD2")                           # xor edx,edx
    emit(b"\x41\xB8" + struct.pack("<I", 8))    # mov r8d,8
    emit(b"\x41\xB9" + struct.pack("<I", 0x3000))  # mov r9d,MEM_COMMIT|MEM_RESERVE
    emit(b"\xC7\x44\x24\x20" + struct.pack("<I", 4))  # mov dword [rsp+0x20],PAGE_READWRITE
    call(5)                                     # VirtualAllocEx: room for the cookie
    emit(b"\x48\x85\xC0"); skip_if(0x84)
    emit(b"\x48\x89\x44\x24\x20")               # mov [rsp+0x20],rax       the thread's parameter
    emit(b"\x48\x83\x64\x24\x28\x00")           # and qword [rsp+0x28],0   flags
    emit(b"\x48\x83\x64\x24\x30\x00")           # and qword [rsp+0x30],0   thread id
    rcx_process()
    emit(b"\x31\xD2")                           # xor edx,edx
    emit(b"\x45\x31\xC0")                       # xor r8d,r8d
    emit(b"\x49\x89\xD9")                       # mov r9,rbx               where the thread starts
    call(6)                                     # CreateRemoteThread
    for at in skips:
        code[at:at + 4] = struct.pack("<i", len(code) - (at + 4))
    put(O_COMBASE, wide("combase.dll", 0x20))
    put(O_FUNC, b"CoIncrementMTAUsage\0")

emit(b"\x48\x8B\x0D"); emit(rel(O_PI))          # mov rcx,[pi.hProcess]
emit(b"\xBA\xFF\xFF\xFF\xFF")                   # mov edx,-1
emit(b"\xFF\x15"); emit(rel(O_IAT + 8))         # call [WaitForSingleObject]
emit(b"\x31\xC9")                               # xor ecx,ecx
emit(b"\xFF\x15"); emit(rel(O_IAT + 16))        # call [ExitProcess]
assert len(code) < (O_APP if com_mta else O_IMPORT)
put(0, bytes(code))

# PE headers
dos = bytearray(0x40)
dos[0:2] = b"MZ"
struct.pack_into("<I", dos, 0x3C, 0x40)
coff = struct.pack("<HHIIIHH", 0x8664, 1, 0, 0, 0, 0xF0, 0x0022)
opt = struct.pack(
    "<HBBIIIIIQIIHHHHHHIIIIHHQQQQII",
    0x20B, 14, 0, 0x200, 0x200, 0, SEC_RVA, SEC_RVA,
    0x140000000, 0x1000, FILE_ALIGN, 6, 0, 0, 0, 6, 0,
    0, SEC_RVA + SEC_SIZE, 0x200, 0, 3, 0x8160,
    0x100000, 0x1000, 0x100000, 0x1000, 0, 16)
dirs = bytearray(16 * 8)
struct.pack_into("<II", dirs, 8, SEC_RVA + O_IMPORT, 40)       # import table
struct.pack_into("<II", dirs, 12 * 8, SEC_RVA + O_IAT, 8 * len(names))  # IAT
section = struct.pack("<8sIIIIIIHHI", b".text", SEC_SIZE, SEC_RVA, SEC_SIZE, 0x200, 0, 0, 0, 0, 0xE0000060)
hdr = bytes(dos) + b"PE\0\0" + coff + opt + bytes(dirs) + section
hdr = hdr.ljust(0x200, b"\0")
with open(out, "wb") as f:
    f.write(hdr + bytes(sec))
