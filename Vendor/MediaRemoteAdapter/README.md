# MediaRemote Adapter source

This directory contains the minimal source closure used by HiddenIsland for
`get`, `stream`, `send`, and `seek`.

- Upstream: https://github.com/ungive/mediaremote-adapter
- Revision: `73f14ab1568371e6e3c44063f21c34c5e2712c4d`
- License: BSD-3-Clause, preserved in `LICENSE`

The Objective-C and Perl files are unchanged from that revision. The local
`CMakeLists.txt` limits the build to the four commands used by HiddenIsland and
does not build the upstream test client, because that client can briefly
register synthetic system Now Playing state.
