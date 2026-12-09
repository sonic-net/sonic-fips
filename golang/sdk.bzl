"""Prepare the Go SDK rules_go compiles the FIPS Go tools with.

rules_go builds the standard library from the SDK's src/ and runs its
compiler, assembler and linker. This takes the go.dev release that the
prepared golang_src VERSION file names, checking the SHA-256 go.dev publishes
for it, and replaces its src/ with golang_src's, so the standard library has
the same golang-fips, Debian and SONiC patches as the packaged source. Wrap
the result with rules_go's go_wrap_sdk_rule.
"""

load("@io_bazel_rules_go//go/private:sdk.bzl", "fetch_sdks_by_version")

def _fips_go_sdk_impl(ctx):
    source = ctx.path(ctx.attr.source).dirname
    # The SDK takes the whole prepared src/, so a patch change must refetch it.
    ctx.watch_tree(source.get_child("src"))
    version = ctx.read(ctx.attr.source).splitlines()[0]
    if not version.startswith("go"):
        fail("Unexpected Go VERSION: " + version)
    version = version[len("go"):]

    sdks = fetch_sdks_by_version(ctx)
    platform = "linux_" + ctx.attr.goarch
    if version not in sdks or platform not in sdks[version]:
        fail("go.dev publishes no {} SDK for Go {}".format(platform, version))
    filename, sha256 = sdks[version][platform]
    ctx.download_and_extract(
        url = ["https://dl.google.com/go/" + filename],
        sha256 = sha256,
        stripPrefix = "go",
    )

    # Keep the files `go tool dist` generated for the release; they aren't
    # sources. The SONiC default patch then applies to one of them.
    generated = [
        "cmd/cgo/zdefaultcc.go",
        "cmd/go/internal/cfg/zdefaultcc.go",
        "cmd/internal/objabi/zbootstrap.go",
        "internal/buildcfg/zbootstrap.go",
        "internal/runtime/sys/zversion.go",
        "time/tzdata/zzipdata.go",
    ]
    script = "set -eu; mv src release-src; cp -a \"$1/src\" src; shift\n" + \
             "for path; do test ! -e \"src/$path\"; cp -a \"release-src/$path\" \"src/$path\"; done\n" + \
             "rm -rf release-src\n"
    result = ctx.execute(["/bin/sh", "-c", script, "sh", str(source)] + generated)
    if result.return_code:
        fail("Replacing the SDK's src/ with golang_src's failed: " + result.stderr)
    ctx.patch(ctx.attr.sdk_defaults_patch, strip = 1)
    ctx.file("ROOT", "")
    ctx.file("BUILD.bazel", 'exports_files(["ROOT"], visibility = ["//visibility:public"])\n')

fips_go_sdk = repository_rule(
    implementation = _fips_go_sdk_impl,
    attrs = {
        "goarch": attr.string(mandatory = True, values = ["amd64", "arm64"]),
        "sdk_defaults_patch": attr.label(mandatory = True, allow_single_file = True),
        "source": attr.label(mandatory = True, allow_single_file = True, doc = "The prepared Go source's VERSION file."),
    },
)
