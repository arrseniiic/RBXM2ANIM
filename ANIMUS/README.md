# ANIMUS

**Roblox Animation & Audio Logger**  
Engineering: **arsenic (@arrseniiic) & J.A.R.V.I.S.**

## Included

- Local-character animation logging through `Animator.AnimationPlayed`.
- Initial scan of currently playing local animation tracks.
- Client-visible Sound playback logging.
- Duplicate filtering by asset ID.
- Instant display switching between animation/audio names and IDs.
- Search, selection, copy-ID, manual animation ID entry, playback, stop, and loop controls.
- Export of selected or all logged, accessible animation keyframes to `.anim` files through executor file APIs.
- Export history, responsive in-game UI, draggable window, and restart cleanup.

## Run

Execute `ANIMUS.lua` in a Roblox client executor that supports the required Roblox APIs. File export requires `writefile`; folder creation uses `makefolder` and `isfolder` when available.

## Export compatibility

The exporter writes the binary KeyframeSequence format emitted by the fixed RBXM2ANIM converter:

1. UTF-8 sequence name prefixed by a little-endian 16-bit byte length.
2. Little-endian 32-bit keyframe count.
3. For each keyframe: float32 time, uint32 pose count.
4. For each pose: name, float32 weight, easing style, easing direction, and 12 float32 CFrame components.

Files are written under the executor's `ANIMUS/` directory when folder APIs are available; otherwise they are written to the executor's root file area.

**Important:** observing an AnimationId does not expose the asset's keyframes. Export therefore calls Roblox's `KeyframeSequenceProvider:GetKeyframeSequenceAsync` and succeeds only when the client is permitted to retrieve the sequence. ANIMUS does not bypass asset permissions. Audio logging records client-visible metadata; it does not extract or download audio media.

## Runtime notes

This is executor-side LuaU, not a Studio plugin. It uses Roblox runtime UI instances and does not require Studio-only services. Actual API availability and file APIs vary between executors.
