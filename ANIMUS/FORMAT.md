# ANIMUS export format

ANIMUS writes the same binary record layout as the `convert()` function in the fixed RBXM2ANIM converter. The file extension is `.anim`.

All integers and float32 values are little-endian. Strings are UTF-8 and use a uint16 byte-length prefix.

## Layout

| Field | Type | Meaning |
|---|---|---|
| Sequence name | string | uint16 byte length, then UTF-8 bytes |
| Keyframe count | uint32 | Number of direct Keyframe children |
| Keyframe time | float32 | Seconds from animation start |
| Pose count | uint32 | Number of Pose descendants in that keyframe |
| Pose name | string | Pose.Name |
| Pose weight | float32 | Pose.Weight |
| Easing style | string | Enum name, e.g. Linear or Cubic |
| Easing direction | string | Enum name, e.g. In, Out, InOut |
| CFrame | 12 × float32 | X, Y, Z, R00, R01, R02, R10, R11, R12, R20, R21, R22 |

The keyframe record repeats for each keyframe; the pose record repeats for each pose.

## Export constraints

- A logged animation ID is metadata, not the animation's keyframe payload.
- ANIMUS asks Roblox's `KeyframeSequenceProvider` for the sequence. Export succeeds only when that API returns a sequence to the client.
- Asset permissions are respected. ANIMUS does not bypass access restrictions.
- The executor must provide `writefile`; `makefolder` and `isfolder` are used when available.
- The output is the RBXM2ANIM converter's KeyframeSequence interchange format with an `.anim` extension. It is not a claim that the file is a Roblox-published animation asset or a universal interchange standard.
