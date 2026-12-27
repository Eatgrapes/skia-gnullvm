import argparse
import hashlib
from pathlib import Path
import shutil
import subprocess
import tarfile


parser = argparse.ArgumentParser()
parser.add_argument("--package", type=Path, required=True)
parser.add_argument("--llvm-mingw", type=Path, required=True)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()

package = args.package
version = (package / "tag.txt").read_text().strip()
key = (package / "key.txt").read_text().strip()
binding_archive = package / "libskia-bindings.a"
runtime = args.llvm_mingw / "x86_64-w64-mingw32" / "lib"
archives = [binding_archive]
archives += [runtime / name for name in [
    "libc++.a", "libc++abi.a", "libunwind.a", "libwinpthread.a", "libuuid.a", "liboleaut32.a",
]]
for entry in archives:
    if not entry.is_file():
        raise FileNotFoundError(entry)
mri = [f"CREATE {(package / 'skia-bindings.lib').resolve().as_posix()}"]
mri += [f"ADDLIB {entry.resolve().as_posix()}" for entry in archives]
mri += ["SAVE", "END", ""]
subprocess.run([str(args.llvm_mingw / "bin" / "llvm-ar.exe"), "-M"],
               input="\n".join(mri), text=True, check=True)
shutil.copyfile(args.llvm_mingw / "LICENSE.TXT", package / "LICENSE-LLVM-MinGW.txt")

output = args.output / version
output.mkdir(parents=True, exist_ok=True)
archive = output / f"skia-binaries-{key}.tar.gz"
with tarfile.open(archive, "w:gz", compresslevel=6) as tar:
    for entry in sorted(package.iterdir()):
        if entry == binding_archive:
            continue
        name = f"{entry.stem.removeprefix('lib')}.lib" if entry.suffix == ".a" else entry.name
        tar.add(entry, arcname=f"skia-binaries/{name}", recursive=False)
with archive.open("rb") as stream:
    checksum = hashlib.file_digest(stream, "sha256").hexdigest()
archive.with_name(archive.name + ".sha256").write_text(f"{checksum}  {archive.name}\n")
print(archive)
print(f"SHA256: {checksum}")
