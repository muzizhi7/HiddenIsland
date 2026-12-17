# Media integration

HiddenIsland builds MediaRemote Adapter from the pinned BSD-3-Clause source in
`Vendor/MediaRemoteAdapter`. Run:

```bash
bash scripts/build-media.sh
```

The build produces these three bundle inputs:

```text
.build/media/MediaRemoteAdapter.framework
.build/media/mediaremote-adapter.pl
.build/media/LICENSE
```

Place them under `HiddenIsland.app/Contents/Resources/MediaRemoteAdapter/`.
The framework is loaded by `/usr/bin/perl`; the application does not link it.
`MediaMonitor` also resolves the `.build/media` paths during local development.

The upstream test client is intentionally not built or invoked. Its fallback
test can briefly publish synthetic Now Playing state when no player is active.
The normal read-only check is:

```bash
/usr/bin/perl .build/media/mediaremote-adapter.pl \
  "$PWD/.build/media/MediaRemoteAdapter.framework" get --micros --no-artwork
```

`null` means the adapter answered successfully and no eligible current media
was reported. It must not be treated as a successful playback detection.

Skip controls honor an explicit `prohibitsSkip` value. Some mainstream players
omit that field, so Apple Music, Spotify, NetEase Music, and QQ Music use a
narrow bundle-ID fallback. Apple Music was detected in the current environment;
the other players remain compatibility targets until their controls are tested.

Before sending a command, `MediaMonitor` performs a fresh read and rejects a
different source; seek also rejects a changed track. MediaRemote commands are
global rather than source-addressed, so a player switch in the small interval
between that read and the command cannot be eliminated by this adapter API.
