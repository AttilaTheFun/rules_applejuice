"""A toolchain's identity: what every action that runs one of its tools carries in its key."""

def toolchain_identity(inputs):
    """`xcode:<sha256>+macos:<sha256>` or `toolchain:<sha256>`: the contents' hashes, not where they come from.

    (The extension appends the repository rule's version: a change in what it writes re-keys every action.)

    A mirror or a local copy of the same file is the same toolchain, so a remote cache hit survives a change of URL.
    """
    if "toolchain" in inputs:
        return "toolchain:" + inputs["toolchain"]["sha256"]
    return "xcode:%s+macos:%s" % (inputs["xcode"]["sha256"], inputs["macos"]["sha256"])
