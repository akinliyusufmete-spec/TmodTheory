"""Writes MaskCube.glb: a 1x1x1 cube whose vertex colours have alpha 0.

Imported into Roblox as a MeshPart, a 0-alpha mesh draws nothing inside a
ViewportFrame but still writes depth, so it erases what's behind it and the
real world shows through (ViewportFrame masking,
https://devforum.roblox.com/t/viewportframe-masking/2964839). MaskedView uses
it to cut walls out of the "It's still you." clone.

    python3 tools/make_mask_cube.py [out.glb]

Pure standard library. 24 vertices (flat normals per face), 12 triangles.
"""

import json
import struct
import sys

FACES = [
    # normal, the two in-plane axes (u, v) with u x v = normal
    ((1, 0, 0), (0, 0, -1), (0, 1, 0)),
    ((-1, 0, 0), (0, 0, 1), (0, 1, 0)),
    ((0, 1, 0), (1, 0, 0), (0, 0, -1)),
    ((0, -1, 0), (1, 0, 0), (0, 0, 1)),
    ((0, 0, 1), (1, 0, 0), (0, 1, 0)),
    ((0, 0, -1), (-1, 0, 0), (0, 1, 0)),
]


def build():
    positions, normals, colors, indices = [], [], [], []
    for n, u, v in FACES:
        base = len(positions)
        for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            positions.append(tuple(0.5 * n[i] + 0.5 * su * u[i] + 0.5 * sv * v[i] for i in range(3)))
            normals.append(tuple(float(c) for c in n))
            colors.append((1.0, 1.0, 1.0, 0.0))  # white, alpha 0: the mask
        indices += [base, base + 1, base + 2, base, base + 2, base + 3]
    return positions, normals, colors, indices


def main(out):
    positions, normals, colors, indices = build()
    pos = b"".join(struct.pack("<3f", *p) for p in positions)
    nrm = b"".join(struct.pack("<3f", *p) for p in normals)
    col = b"".join(struct.pack("<4f", *c) for c in colors)
    idx = b"".join(struct.pack("<H", i) for i in indices)
    idx += b"\0" * ((4 - len(idx) % 4) % 4)
    blob = pos + nrm + col + idx
    views = []
    offset = 0
    for chunk, target in ((pos, 34962), (nrm, 34962), (col, 34962), (idx, 34963)):
        views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(chunk), "target": target})
        offset += len(chunk)
    gltf = {
        "asset": {"version": "2.0", "generator": "TmodTheory make_mask_cube.py"},
        "scene": 0,
        "scenes": [{"nodes": [0]}],
        "nodes": [{"mesh": 0, "name": "MaskCube"}],
        "meshes": [{
            "name": "MaskCube",
            "primitives": [{
                "attributes": {"POSITION": 0, "NORMAL": 1, "COLOR_0": 2},
                "indices": 3,
                "material": 0,
            }],
        }],
        "materials": [{
            "name": "Mask",
            "alphaMode": "BLEND",
            "pbrMetallicRoughness": {"baseColorFactor": [1, 1, 1, 1], "metallicFactor": 0, "roughnessFactor": 1},
        }],
        "buffers": [{"byteLength": len(blob)}],
        "bufferViews": views,
        "accessors": [
            {"bufferView": 0, "componentType": 5126, "count": 24, "type": "VEC3",
             "min": [-0.5, -0.5, -0.5], "max": [0.5, 0.5, 0.5]},
            {"bufferView": 1, "componentType": 5126, "count": 24, "type": "VEC3"},
            {"bufferView": 2, "componentType": 5126, "count": 24, "type": "VEC4"},
            {"bufferView": 3, "componentType": 5123, "count": len(indices), "type": "SCALAR"},
        ],
    }
    js = json.dumps(gltf, separators=(",", ":")).encode()
    js += b" " * ((4 - len(js) % 4) % 4)
    body = struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(blob), 0x004E4942) + blob
    with open(out, "wb") as f:
        f.write(struct.pack("<III", 0x46546C67, 2, 12 + len(body)) + body)
    print(f"wrote {out} ({12 + len(body)} bytes)")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "tools/assets/MaskCube.glb")
