#!/usr/bin/env python3
"""Check that salsa.debian.org submodules match Debian's signed source packages.

For each submodule, read the version from debian/changelog at the pinned
commit and find that source package in a Debian archive index. Trust comes
from the archive: the InRelease file must verify against the Debian archive
keyring, it gives the SHA-256 of Sources.xz, and Sources gives the SHA-256 of
the .dsc and the tarballs. The source is unpacked and compared, file by
file, with the git tree at the pinned commit.

Only salsa submodules are checked. Upstream sources taken from elsewhere,
such as src/cpython for python3, are not compared with Debian's orig tarball.

Usage: check_debian_source.py [--changed-from REV] [PATH...]
With no PATH, every submodule in PACKAGES is checked.
"""

import argparse
import hashlib
import json
import lzma
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import urllib.request

KEYRING = "/usr/share/keyrings/debian-archive-keyring.gpg"
MIRROR = "https://deb.debian.org"
SNAPSHOT = "https://snapshot.debian.org"
SUITES = ("unstable", "testing", "stable", "proposed-updates", "oldstable",
          "oldstable-proposed-updates", "experimental")
SECURITY_SUITES = ("stable-security", "oldstable-security")

# Every salsa submodule, the source package it must match, and the known
# differences between its tree and that package. Anything else fails.
PACKAGES = {
    # ssh-team keeps the quilt patches applied in git. Compare with the patched
    # source, leaving out the .pc/ directory dpkg-source uses to track them.
    "src/openssh": {"package": r"openssh", "patches_applied": True},
    # cpython-team/python3 only holds debian/ (upstream is the src/cpython
    # submodule), plus a top-level .gitignore that dpkg-source never packs.
    "src/python3": {"package": r"python3\.\d+", "only": "debian/",
                    "git_only": {".gitignore"}},
    "src/golang-debian": {"package": r"golang-1\.\d+"},
    # Upstream's own submodules are empty directories in the orig tarball,
    # which git cannot record.
    "src/openssl": {"package": r"openssl", "empty_dirs": {
        "cloudflare-quiche", "fuzz/corpora", "oqs-provider", "pkcs11-provider",
        "python-ecdsa", "tlsfuzzer", "tlslite-ng", "wycheproof",
    }},
    "src/krb5": {"package": r"krb5"},
}


def run(*args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, **kwargs).stdout


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "sonic-fips-ci"})
    try:
        with urllib.request.urlopen(request, timeout=300) as response:
            return response.read()
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise


def paragraphs(text):
    """Parse deb822 text into a list of {field: value} dicts."""
    result, current, key = [], {}, None
    for line in text.splitlines():
        if not line.strip():
            if current:
                result.append(current)
            current, key = {}, None
        elif line[0] in " \t" and key:
            current[key] += "\n" + line.strip()
        else:
            key, _, value = line.partition(":")
            current[key] = value.strip()
    if current:
        result.append(current)
    return result


def checksums(value):
    """Map name -> (sha256, size) from a Checksums-Sha256 or SHA256 field."""
    entries = {}
    for line in value.strip().splitlines():
        digest, size, name = line.split()
        entries[name] = (digest, int(size))
    return entries


def verified(data, digest, size, what):
    if data is None:
        sys.exit(f"error: {what} is listed in the signed index but not found")
    if len(data) != size or hashlib.sha256(data).hexdigest() != digest:
        sys.exit(f"error: {what} does not match the SHA-256 the signed index lists")
    return data


_sources = {}


def sources(base, suite, workdir):
    """Return the Sources stanzas of base/dists/suite, verified via InRelease."""
    url = f"{base}/dists/{suite}"
    if url not in _sources:
        _sources[url] = []
        inrelease = fetch(f"{url}/InRelease")
        if inrelease is not None:
            signed = os.path.join(workdir, "InRelease")
            with open(signed, "wb") as f:
                f.write(inrelease)
            result = subprocess.run(
                ["gpgv", "--keyring", KEYRING, "--output", "-", signed],
                capture_output=True)
            if result.returncode:
                sys.exit(f"error: {url}/InRelease does not verify against {KEYRING}:\n"
                         + result.stderr.decode(errors="replace"))
            release = paragraphs(result.stdout.decode())[0]
            digest, size = checksums(release["SHA256"])["main/source/Sources.xz"]
            # by-hash avoids a race with a mirror that is half way through a sync.
            data = (fetch(f"{url}/main/source/by-hash/SHA256/{digest}")
                    or fetch(f"{url}/main/source/Sources.xz"))
            data = verified(data, digest, size, f"{url}/main/source/Sources.xz")
            _sources[url] = paragraphs(lzma.decompress(data).decode())
    return _sources[url]


def suites(archive, distribution):
    """Suites to search in archive ("debian" or "debian-security"), in order."""
    names = SECURITY_SUITES if archive == "debian-security" else SUITES
    if distribution.endswith("-security") == (archive == "debian-security"):
        names = (distribution,) + names
    return names


def snapshots(package, version):
    """Snapshot archive bases from the time the .dsc was first published."""
    dsc = f"{package}_{version.split(':', 1)[-1]}.dsc"
    data = fetch(f"{SNAPSHOT}/mr/package/{package}/{version}/srcfiles?fileinfo=1")
    if data is None:
        return []
    return [(info["archive_name"], f"{SNAPSHOT}/archive/{info['archive_name']}/{info['first_seen']}")
            for infos in json.loads(data)["fileinfo"].values()
            for info in infos if info["name"] == dsc]


def find_source(package, version, distribution, workdir):
    """Return (pool URL, Sources stanza) for package/version."""
    def search(archive, base):
        for suite in suites(archive, distribution):
            for stanza in sources(base, suite, workdir):
                if stanza.get("Package") == package and stanza.get("Version") == version:
                    print(f"  found in {base}/dists/{suite}")
                    return f"{base}/{stanza['Directory']}", stanza
        return None

    archives = ["debian", "debian-security"]
    if distribution.endswith("-security"):
        archives.reverse()
    for archive in archives:
        found = search(archive, f"{MIRROR}/{archive}")
        if found:
            return found
    for archive, base in snapshots(package, version):
        found = search(archive, base)
        if found:
            return found
    sys.exit(f"error: {package} {version} is not in any signed Debian archive index")


def git_tree(repo, commit):
    """Map path -> (mode, blob id) for the git tree at commit."""
    tree = {}
    for entry in run("git", "-C", repo, "ls-tree", "-r", "-z", commit).split(b"\0"):
        if entry:
            info, path = entry.split(b"\t", 1)
            mode, _, blob = info.split()
            tree[path.decode(errors="surrogateescape")] = (mode.decode(), blob.decode())
    return tree


def unpacked_tree(root):
    """Map path -> (mode, blob id) like git_tree, plus the list of empty dirs."""
    tree, empty = {}, []
    for directory, dirs, files in os.walk(root):
        if not dirs and not files:
            empty.append(os.path.relpath(directory, root))
        for name in dirs + files:
            full = os.path.join(directory, name)
            info = os.lstat(full)
            if stat.S_ISDIR(info.st_mode):
                continue
            if stat.S_ISLNK(info.st_mode):
                mode, data = "120000", os.fsencode(os.readlink(full))
            else:
                mode = "100755" if info.st_mode & 0o111 else "100644"
                with open(full, "rb") as f:
                    data = f.read()
            blob = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
            tree[os.path.relpath(full, root)] = (mode, blob)
    return tree, empty


def check(path, workdir):
    commit = run("git", "rev-parse", f"HEAD:{path}").decode().strip()
    print(f"{path} at {commit}")
    if subprocess.run(["git", "-C", path, "cat-file", "-e", f"{commit}^{{commit}}"],
                      capture_output=True).returncode:
        run("git", "submodule", "update", "--init", "--depth", "1", "--", path)
    changelog = run("git", "-C", path, "show", f"{commit}:debian/changelog").decode()
    match = re.match(r"(\S+) \(([^)]+)\) ([^;\s]+)", changelog)
    if not match:
        sys.exit(f"error: cannot parse the first line of {path}/debian/changelog")
    package, version, distribution = match.groups()
    print(f"  debian/changelog: {package} {version} {distribution}")
    expected = PACKAGES[path]
    if not re.fullmatch(expected["package"], package):
        sys.exit(f"error: {path} is source package {package}, expected {expected['package']}")

    pool, stanza = find_source(package, version, distribution, workdir)
    download = tempfile.mkdtemp(dir=workdir)
    files = checksums(stanza["Checksums-Sha256"])
    for name, (digest, size) in files.items():
        data = verified(fetch(f"{pool}/{name}"), digest, size, name)
        with open(os.path.join(download, name), "wb") as f:
            f.write(data)
    dsc = next(name for name in files if name.endswith(".dsc"))
    unpacked = os.path.join(workdir, "unpacked")
    patches = [] if expected.get("patches_applied") else ["--skip-patches"]
    run("dpkg-source", *patches, "-x", os.path.join(download, dsc), unpacked)
    if patches == []:
        shutil.rmtree(os.path.join(unpacked, ".pc"), ignore_errors=True)

    prefix = expected.get("only", "")
    want, empty = unpacked_tree(unpacked)
    want = {name: entry for name, entry in want.items() if name.startswith(prefix)}
    have = git_tree(path, commit)
    git_only = have.keys() - want.keys() - expected.get("git_only", set())
    problems = [f"only in git: {name}" for name in sorted(git_only)]
    problems += [f"only in {dsc}: {name}" for name in sorted(want.keys() - have.keys())]
    problems += [f"differs: {name} (git {have[name][0]} {have[name][1][:12]}, "
                 f"source {want[name][0]} {want[name][1][:12]})"
                 for name in sorted(have.keys() & want.keys()) if have[name] != want[name]]
    unexpected = set(n for n in empty if n.startswith(prefix)) - expected.get("empty_dirs", set())
    problems += [f"empty directory only in {dsc}: {name}" for name in sorted(unexpected)]
    for problem in problems:
        print("  " + problem)
    if problems:
        print(f"  FAIL: {path} does not match {dsc}")
        return False
    print(f"  OK: {len(have)} files match {dsc}")
    return True


def salsa_submodules():
    """Return the PACKAGES paths, checking .gitmodules lists exactly those on salsa."""
    config = run("git", "config", "-f", ".gitmodules", "--get-regexp",
                 r"^submodule\..*\.url$").decode()
    salsa = set()
    for line in config.splitlines():
        key, url = line.split(None, 1)
        name = key[len("submodule."):-len(".url")]
        path = run("git", "config", "-f", ".gitmodules", f"submodule.{name}.path")
        path = path.decode().strip()
        if url.startswith("https://salsa.debian.org/"):
            salsa.add(path)
        elif path in PACKAGES:
            sys.exit(f"error: {path} must come from salsa.debian.org, not {url}")
    if salsa != PACKAGES.keys():
        sys.exit(f"error: salsa submodules {sorted(salsa)} do not match PACKAGES "
                 f"{sorted(PACKAGES)}")
    return list(PACKAGES)


def changed(path, rev):
    old = subprocess.run(["git", "rev-parse", "-q", "--verify", f"{rev}:{path}"],
                         capture_output=True).stdout
    return old != run("git", "rev-parse", f"HEAD:{path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--changed-from", metavar="REV",
                        help="only check submodules whose commit differs from REV")
    parser.add_argument("paths", nargs="*")
    args = parser.parse_args()
    known = salsa_submodules()
    paths = [p.rstrip("/") for p in args.paths] or known
    for path in set(paths) - set(known):
        sys.exit(f"error: {path} is not a salsa submodule listed in PACKAGES")
    if args.changed_from:
        paths = [p for p in paths if changed(p, args.changed_from)]
    if not paths:
        print("No salsa submodule changed.")
        return
    results = []
    for path in paths:
        with tempfile.TemporaryDirectory() as workdir:
            results.append(check(path, workdir))
    if not all(results):
        sys.exit(1)


if __name__ == "__main__":
    main()
