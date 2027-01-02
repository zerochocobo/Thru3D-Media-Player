"""Offline, Windows-only companion build. The Android work tree and bindings are read-only."""
from pathlib import Path
import hashlib
import os
import shutil
import subprocess
import sys
import uuid
import zipfile

from isolation import ROOT, safe

CACHE = ROOT / ".cache/openlist"
GO = CACHE / "go/bin/go.exe"
ADAPTERS = ROOT / "cloud/openlist"
WINDOWS = ROOT / "app/pcvr/cloud"
ENV = ROOT / "tools/environment"
OUT = ROOT / "build/pcvr/cloud"
REV = "2bdf16d5967d0a403f67d809efd5a418b8f5bd30"
PIN = "7276424f72a2a5b78ec754a9559bdee25d4e32610b2d9321f17496e31768bad7"
PATCHES = [ENV / ("openlist-" + name + ".patch") for name in ("request-context", "copy", "first-parts")]
ZIP = ENV / "Set-OpenListZipCompatibility.ps1"


def command(args, work=None):
    env = {**os.environ, "GOTOOLCHAIN":"local", "GOOS":"windows", "GOARCH":"amd64", "CGO_ENABLED":"0",
           "GOROOT":str(CACHE / "go"), "GOPATH":str(OUT / "gopath"), "GOMODCACHE":str(OUT / "modules"),
           "GOCACHE":str(OUT / "gocache"), "GOTMPDIR":str(OUT / "gotmp"), "GOFLAGS":"",
           "GOPROXY":(CACHE/"modules/cache/download").as_uri(), "GOWORK":"off",
           "TMP":str(OUT/"gotmp"), "TEMP":str(OUT/"gotmp")}
    subprocess.run(args, cwd=work or ROOT, env=env, check=True)


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def replace(path, old, new):
    text = path.read_text("utf-8")
    if text.count(old) != 1:
        raise ValueError(f"Review {path.name}: {old}")
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


def adapt(source):
    """The shared drive sources with what Windows needs changed. May run again over the same tree."""
    for adapter in sorted(ADAPTERS.rglob("*.go")):
        if adapter.parent == ADAPTERS:
            dest = source / "cloudcore"
        else:
            dest = source / ("pkg" if adapter.parent.name == "gowebdav" else "drivers") / adapter.parent.name
        dest.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(adapter, dest / adapter.name)
    # Only the disposable Windows driver can recover an interrupted private
    # session. An empty in-memory view after a restart does not prove show=0.
    replace(source / "drivers/115/player_private.go", 'return fail(d.lockHidden(ctx))',
            'if id == "pcvr-relock" { d.privateDirty = true }\n\t\treturn fail(d.lockHidden(ctx))')
    # This private build never owns a scratch directory. Never run a recursive
    # OpenList cleanup in a directory containing the executable or user files.
    core = source / "cloudcore/cloudcore.go"
    replace(core, 'filepath.Join(dataDir, "config.json")', 'flags.ConfigPath')
    replace(core, 'cfg := conf.DefaultConfig(dataDir)', '''flags.ConfigPath = filepath.Join(dataDir, "pcvr-cloud.config.json")
    cfg := conf.DefaultConfig(dataDir)
    cfg.Database.DBFile = filepath.Join(dataDir,"pcvr-cloud.db")
    cfg.TempDir = dataDir''')
    replace(source / "internal/bootstrap/config.go", 'func CleanTempDir() {',
            'func CleanTempDir() {\n\tif flags.ConfigPath != "" { return }')
    # Keep comicIndex, listing, page validation and codecs from Cloudcore.
    # Adapt only the source and result buffer for an isolated read-only process.
    comic = source / "cloudcore/comic_archive.go"
    replace(comic, "type comicSource struct {", "type comicSource struct {\n\twindowsFile io.ReaderAt")
    replace(comic, "type comicSession struct {", "type comicSession struct {\n\twindowsPage []byte")
    replace(comic, "s.lastRead = time.Now()\n\treq, _ := http.NewRequestWithContext", """s.lastRead = time.Now()
    if s.windowsFile != nil {
        data := make([]byte,n)
        _, err := s.windowsFile.ReadAt(data,off)
        return data,err
    }
    req, _ := http.NewRequestWithContext""")
    replace(comic, "filename := filepath.Join(c.dir,", """if c.source.windowsFile != nil {
        c.windowsPage = data
        return "",nil
    }
    filename := filepath.Join(c.dir,""")
    # The caller names its own temporary file. A name of a drive may not exist on Windows.
    replace(source / "cloudcore/cloud_upload.go", "filepath.Base(src.local) != t.Name || ", "")
    shutil.copyfile(WINDOWS / "core/windows_pages.go", source / "cloudcore/windows_pages.go")


def prepare():
    archive = CACHE / "openlist.zip"
    if digest(archive) != PIN:
        raise ValueError("Review pinned OpenList distribution")
    for name in ("gocache", "gotmp"):
        safe(OUT / name).mkdir(parents=True,exist_ok=True)
    work = safe(OUT / ("try-" + uuid.uuid4().hex[:9]))
    with zipfile.ZipFile(archive) as z:
        z.extractall(work)
    source = work / ("OpenList-" + REV)
    for patch in PATCHES:
        command(["git", "apply", "--no-index", "--whitespace=nowarn", "--directory=" +
                 source.relative_to(ROOT).as_posix(), str(patch)])
    replace(source / "internal/model/storage.go", 'json:"addition" gorm:"type:text"',
            'json:"addition" gorm:"type:text;serializer:vrpp_secret"')
    adapt(source)
    public = source / "public/dist"
    public.mkdir(exist_ok=True)
    (public / "index.html").write_text("<!doctype html><title>Thru3D</title>",encoding="ascii")
    command(["pwsh","-NoProfile","-File",str(ZIP),"-Source",str(source),"-Go",str(GO),
             "-ModuleCache",str(CACHE / "modules")])
    return source


# Of the modules named below, as Go recorded them. With these it need not ask the checksum server, which this
# network does not always reach.
SUMS = {
    "crypto@v0.57.0 zip": "h1:3ZVCjf8Ggz7zneR/EHRVx68Ctf+2pmIMP2UFhh9cC6M=",
    "crypto@v0.57.0 mod": "h1:Fdz0i5U6CoizGwLda9DttjSk6qlZo25zYNtR+ycvuZA=",
    "image@v0.46.0 zip": "h1:b1+oYj0Jbp6K5MDT4i4/eZpYlk3V8SJhhDKh6LBHAyQ=",
    "image@v0.46.0 mod": "h1:3B3W05VGVQyuXucLINLjXKrqISASfi4Xj+iCVkLMwew=",
    "net@v0.59.0 zip": "h1:5zfYln+w5XCxwrnMMJPufRgNoXEaGxl0wo5GqPXyues=",
    "net@v0.59.0 mod": "h1:2DA/G1UfVbCpQPeWTmMPGY7Cs2PkBkwu743bVX5PIVg=",
    "sync@v0.23.0 zip": "h1:KameEIfc1IkluZyXWLn39Wd4tURc6GbCiISGiZm2bQk=",
    "sync@v0.23.0 mod": "h1:sUUOizhqBxiL6pEWpqNLUiaJn1ShEbZ6BBqskPbjZm0=",
    "sys@v0.48.0 zip": "h1:bbX/i/6MgT9BVLM9RT1thmxL04yeTAhbEz4SyadbXoo=",
    "sys@v0.48.0 mod": "h1:hNLxWAXmnKAxqDtdwIYC4bM9oQPEecfsnNMuSxOs3og=",
    "term@v0.46.0 mod": "h1:+K02xbkittuwc0Am4abfA3Fc+XRGXkvBXNO88NCXPoc=",
    "text@v0.42.0 zip": "h1:JbOZXgfeCPU9gacVtYliJqOhD+zhrEqK4LfdpmlUZqI=",
    "text@v0.42.0 mod": "h1:ojzP1Z+2QtioaF8DTtO8K5q7JWVVYwZKenzujK0Zd0E=",
    "tools@v0.50.0 mod": "h1:7ulVMw3831Mwi5EZD6RomGyffr4VFjuNYXf2BbCEAV0=",
}


def build(source, fixture=False):
    dest = source / "pcvr"
    dest.mkdir(exist_ok=True)
    for f in WINDOWS.glob("*.go"):
        shutil.copyfile(f, dest / f.name)
    versions = "crypto@v0.57.0 image@v0.46.0 net@v0.59.0 sync@v0.23.0 sys@v0.48.0 term@v0.46.0 text@v0.42.0 tools@v0.50.0"
    command([str(GO),"mod","edit","-go=1.26.0", *["-require=golang.org/x/"+v for v in versions.split()]], source)
    sums = source / "go.sum"
    known = sums.read_text("utf8").splitlines()
    for key, value in SUMS.items():
        module, kind = key.split()
        line = "golang.org/x/" + module.replace("@"," ") + ("/go.mod " if kind == "mod" else " ") + value
        if line not in known:
            known.append(line)
    sums.write_text("\n".join(known) + "\n",encoding="utf8",newline="\n")
    command([str(GO), "test", "-trimpath","-buildvcs=false","-mod=mod", "-p", "5", "-vet=off", "-timeout", "120s", "./pcvr"], source)
    if fixture:
        program = source.parent / "CloudFixture.exe"
        command([str(GO), "test", "-c", "-trimpath", "-buildvcs=false","-mod=mod","-vet=off",
                 "-o", str(program),"./pcvr"],source)
        return program
    return compile_program(source)


def compile_program(source):
    target = source.parent / "Thru3D-Cloud.exe"
    command([str(GO), "build", "-mod=mod", "-trimpath", "-buildvcs=false", "-p", "4",
             "-ldflags=-s -w", "-o", str(target), "./pcvr"], source)
    return target


if __name__ == "__main__":
    tree = Path(sys.argv[1]).resolve() if len(sys.argv) == 2 else prepare()
    if not tree.is_relative_to(OUT):
        raise ValueError("Expected PCVR build tree")
    print(tree, flush=True)
    build(tree)
