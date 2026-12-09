*sonic-fips builds:*

[![main build](https://dev.azure.com/mssonic/build/_apis/build/status/Azure.sonic-fips?branchName=main&label=main)](https://dev.azure.com/mssonic/build/_build/latest?definitionId=412&branchName=main)

# SONiC: Software for Open Networking in the Cloud

## sonic-fips

Support Federal Information Processing Standards (FIPS) for SONiC

### To Build
1. Setup build env

   It can be built in the docker container of the image debian:bullseye.
   To install the build tools, you can simply copy and run the [installing script](https://github.com/sonic-net/sonic-fips/blob/112504659c8904a3fbca2803dea4e8203369b16c/.azure-pipelins/build-template.yml#L31).

2. Show build targets

  ```
  $ make list
  target/python3.9_3.9.2-1+fips_amd64.deb
  target/openssh-server_8.4p1-5+deb11u1+fips_amd64.deb
  target/openssl_1.1.1n-0+deb11u3+fips_amd64.deb
  target/symcrypt-openssl_0.3_amd64.deb
  target/golang-1.15_1.15.15-1~deb11u4+fips_all.deb
  target/libk5crypto3_1.18.3-6+deb11u1+fips_amd64.deb
  ```

3. Build

  Make a target as list in step 2
  ```
  make target/symcrypt-openssl_0.3_amd64.deb
  make target/openssl_1.1.1n-0+deb11u3+fips_amd64.deb
  ```
  To build the symcrypt debian packages and openssl packages, it can be simplified to:
  ```
  make symcrypt
  make openssl
  ```
  To make all targets:
  ```
  make all
  ```
### To test

1. Setup kvm env

  ```
  wget 'https://sonic-build.azurewebsites.net/api/sonic/artifacts?branchName=master&platform=vs&target=target%2Fsonic-vs.img.gz' -O sonic-vs.img.gz
  gunzip sonic-vs.img.gz
  virt-install \
    --name test01 \
    --ram 4096 \
    --disk path=/projects/test/test-kvm-3/sonic-vs.img \
    --vcpus 2 \
    --os-type linux \
    --os-variant debian11 \
    --network bridge=virbr0 \
    --graphics vnc,port=5900,listen=0.0.0.0 \
    --console pty,target_type=serial \
    --force --debug --boot hd
  virsh console test01
  ```

2. Download the fips packages

  Skip the step if you want to use you own build packages.
  ```
  wget 'https://sonic-build.azurewebsites.net/api/sonic/artifacts?branchName=main&definitionId=412&artifactName=fips-symcrypt-amd64&format=zip&target=/' -O target.zip
  unzip target.zip
  ```
  You can list all the artifacts: https://sonic-build.azurewebsites.net/ui/sonic/pipelines/412/builds?branchName=main

3. Install the fips packages

  ```
  sudo dpkg -i symcyprt*.deb
  sudo dpkg -i libssl*.deb
  sudo dpkg -i openssl*.deb
  ```

4. Enable FIPS in kvm

  ```
  admin@sonic:~$ sudo sonic-installer set-fips --enable-fips
  Done
  Set FIPS for the image successfully
  ```
  Reboot is requried if the fip option changed. You can verify if the symcrypt engine enabled.

  ```
  admin@sonic:~$ openssl engine -vv | grep symcrypt
  (symcrypt) SCOSSL (SymCrypt engine for OpenSSL)
  admin@sonic:~$ 
  ```

### Bazel

The Bazel build makes the 27 packages SONiC images install, as runtime TARs
with their Debian metadata, for AMD64 and ARM64 on Debian trixie, from the
same sources and patches as the Makefiles. It is the implementation the SONiC
Bazel registry's `sonic-fips` module uses.

| Target | What it is |
| --- | --- |
| `//<component>:<package>.runtime` | the package's installation TAR |
| `//<component>:<package>.runtime_metadata` | its Debian control fields and dependencies |
| `//<component>:<package>.runtime.debug_symbols` | its ELF debug symbols, where it has ELFs |
| `//:runtime_packages.json` | metadata for all 27 packages |
| `//openssl:libcrypto`, `//openssl:libssl`, `//krb5:krb5`, `//krb5:gssapi` | C libraries for other modules |

The components are `symcrypt`, `openssl`, `openssh`, `krb5`, `python` and
`golang`. `tools/bazel/presubmit_targets.txt` lists every package target. To
build them:

```
git submodule update --init --depth 1
git submodule update --init --recursive --depth 1 -- src/SymCrypt
bazel build --target_pattern_file=tools/bazel/presubmit_targets.txt
bazel test //krb5:support_test_base64 //openssh:unit_sshkey_test
```

For ARM64, add
`--platforms=@sonic_build_infra//platforms:aarch64_trixie` and build on an
AMD64 machine (`.bazelrc` keeps `--host_platform` at `x86_64_trixie`): the
ARM64 packages are cross-compiled, because sonic-build-infra's Python build
tools (dtrace, the PGO runtime) only run on x86_64. Building on an ARM64 host
is not supported; the SONiC registry cross-builds ARM64 the same way. The
ARM64 tests run under qemu-user registered with binfmt_misc (Debian's
`qemu-user-binfmt`, plus `libc6:arm64` for the AArch64 loader), which is how CI
runs them on its AMD64 runner.

#### Sources

The sources are the commits the submodules are pinned to, so moving a
submodule (and its `.gitmodules` branch) moves the Bazel build too. The BUILD
files that list source files (OpenSSL, Python, Go) or carry configure data
must still match the new tree; a build that doesn't fails rather than
quietly differing.
`tools/bazel/submodule.bzl` archives each pinned commit with `git archive`;
the working tree, which the Makefiles patch in place, is never read. A Debian
submodule whose `.gitmodules` branch names a `debian/` tag must be at that
tag's version.

Each component's source is then prepared in `MODULE.bazel` by one
`prepared_source` recipe: extract the archive, then apply the same Debian and
SONiC patches as the Makefile, in the same order. Versions, release dates,
sonames and `SOURCE_DATE_EPOCH` come from the prepared source itself
(`debian/changelog`, `VERSION.dat`, `version.json`, Go's `VERSION`,
`CMakeLists.txt`) through `tools/bazel/source_version.bzl`. The Go SDK that
builds the Go tools is the go.dev release named by Go's `VERSION`, checked
against go.dev's published SHA-256, with the prepared Go sources in place of
its own.

To build from release archives instead, as a registry entry does, replace
each `extract` step that reads a `submodule/*.tar` input with archive steps
for the same commit. The comment above the recipes in `MODULE.bazel` lists
which archives match each submodule, and the two recipes whose other steps
change with them (OpenSSH and Go).
