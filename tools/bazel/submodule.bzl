"""Archive the commit a git submodule is pinned to, for prepared_source.

Each component's prepared_source recipe in MODULE.bazel reads the TARs this
rule writes with {"op": "extract", "archive_input": ...} steps; its other steps
are the component's whole source preparation. To build from release archives
instead, as a registry entry does, replace each such extract step with the
archive steps for the same commit; nothing else changes.
"""

# Git writes a tar of the committed tree. The working tree, which a Make build
# patches in place, is never read. Each nested submodule is a separate archive.
_ENV = {"LC_ALL": "C", "TZ": "UTC", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"}

def _git(ctx, directory, args):
    result = ctx.execute(
        ["git", "-c", "core.autocrlf=false", "-c", "core.eol=lf", "-c", "safe.directory=*", "-C", str(directory)] + args,
        environment = _ENV,
    )
    if result.return_code:
        fail("git {} in {} failed:\n{}".format(" ".join(args), directory, result.stderr))
    return result.stdout

def _gitlink(ctx, directory, path, treeish):
    if treeish:
        # "160000 commit <sha>\t<path>"
        entry = _git(ctx, directory, ["ls-tree", treeish, "--", path]).strip()
        fields = entry.split("\t")[0].split(" ")
        if len(fields) != 3 or fields[0] != "160000":
            fail(path + " is not a submodule of " + str(directory) + " at " + treeish)
        return fields[2]

    # The index records the superproject's pin, as `git submodule update` uses it.
    # "160000 <sha> 0\t<path>"
    entry = _git(ctx, directory, ["ls-files", "--stage", "--", path]).strip()
    fields = entry.split("\t")[0].split(" ")
    if len(fields) != 3 or fields[0] != "160000":
        fail(path + " is not a submodule of " + str(directory))
    return fields[1]

def _branch(gitmodules, path):
    section = None
    for line in gitmodules.splitlines():
        line = line.strip()
        if line.startswith("[submodule "):
            section = line[len("[submodule "):].strip("]").strip('"')
        elif section == path and line.startswith("branch") and "=" in line:
            return line.split("=", 1)[1].strip()
    return None

def _dep14(version):
    # DEP-14 tag names replace characters Git refs cannot hold.
    return version.replace("~", "_").replace(":", "%")

def _check_debian_tag(ctx, directory, commit, path, tag):
    changelog = _git(ctx, directory, ["show", commit + ":debian/changelog"])
    header = changelog.split("\n", 1)[0]
    source = header.split(" ", 1)[0]
    version = header.split("(", 1)[1].split(")", 1)[0]
    if tag not in ["debian/" + _dep14(version), "debian/" + source + "-" + _dep14(version)]:
        fail("{} is at Debian {} {}, but .gitmodules names {}; move both together".format(path, source, version, tag))

def _submodule_archive_impl(ctx):
    gitmodules = ctx.path(Label("//:.gitmodules"))
    root = gitmodules.dirname
    if not root.get_child(".git").exists:
        fail("sonic-fips is not a git checkout, so its submodules can't supply sources")

    # Rerun when the superproject's pins change.
    ctx.watch(gitmodules)
    ctx.watch(ctx.path(_git(ctx, root, ["rev-parse", "--path-format=absolute", "--git-path", "index"]).strip()))

    directory = root.get_child(ctx.attr.path)
    commit = _gitlink(ctx, root, ctx.attr.path, None)
    tag = _branch(ctx.read(gitmodules), ctx.attr.path)
    if ctx.attr.nested:
        commit = _gitlink(ctx, directory, ctx.attr.nested, commit)
        directory = directory.get_child(ctx.attr.nested)
        label = ctx.attr.path + "/" + ctx.attr.nested
        init = "git submodule update --init --recursive --depth 1 -- " + ctx.attr.path
    else:
        label = ctx.attr.path
        init = "git submodule update --init --depth 1 -- " + ctx.attr.path
    if not directory.get_child(".git").exists:
        fail("{} is not checked out. Run: {}".format(label, init))
    present = ctx.execute(
        ["git", "-c", "safe.directory=*", "-C", str(directory), "cat-file", "-e", commit + "^{commit}"],
        environment = _ENV,
    )
    if present.return_code:
        fail("{} lacks its pinned commit {}. Run: {}".format(label, commit, init))
    if tag and tag.startswith("debian/") and not ctx.attr.nested:
        _check_debian_tag(ctx, directory, commit, label, tag)

    extra = []
    if ctx.attr.series:
        # Like the Makefile, a directory of patches applies in name order.
        # The series file is added to the archive, next to the patches.
        names = _git(ctx, directory, ["ls-tree", "--name-only", commit + ":" + ctx.attr.series]).splitlines()
        patches = sorted([name for name in names if name.endswith(".patch")])
        if not patches:
            fail("{} has no patches in {}".format(label, ctx.attr.series))
        extra.append("--add-virtual-file={}/series:{}\n".format(ctx.attr.series, "\n".join(patches)))
    _git(ctx, directory, ["archive", "--format=tar", "--output=" + str(ctx.path("source.tar"))] + extra + [commit, "--"] + ctx.attr.paths)

    # Like `git log`, for sources whose build records the commit it came from.
    commit_time = _git(ctx, directory, ["show", "-s", "--date=iso-strict-local", "--format=%cd", commit]).strip()
    ctx.file("git.bzl", "COMMIT = {}\nCOMMIT_TIME = {}\n".format(repr(commit), repr(commit_time)))
    ctx.file("BUILD.bazel", 'exports_files(["source.tar", "git.bzl"], visibility = ["//visibility:public"])\n')

submodule_archive = repository_rule(
    implementation = _submodule_archive_impl,
    attrs = {
        "path": attr.string(mandatory = True, doc = "Submodule path in sonic-fips, such as src/openssl."),
        "nested": attr.string(doc = "A submodule of that submodule, such as 3rdparty/jitterentropy-library."),
        "paths": attr.string_list(doc = "Archive only these paths of the commit, such as debian."),
        "series": attr.string(doc = "Add a quilt series of this directory's *.patch files, in name order, to the archive."),
    },
    doc = "Write source.tar, the tree of the commit sonic-fips pins a submodule to, and git.bzl with that commit and its time.",
)
