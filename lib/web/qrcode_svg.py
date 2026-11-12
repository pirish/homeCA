#!/usr/bin/env python3
"""
Pure-Python ISO/IEC 18004 QR Code SVG generator (Byte mode, ECC Level L, Versions 1-10).
Zero external dependencies required.
"""

from typing import List, Tuple
import html

# Capacities (total codewords, EC codewords per block, num blocks G1, data cw G1, num blocks G2, data cw G2) for ECC Level L
_VERSION_SPECS: List[Tuple[int, int, int, int, int]] = [
    (0, 0, 0, 0, 0),          # placeholder for index 0
    (7, 1, 19, 0, 0),         # v1:  19 bytes
    (10, 1, 34, 0, 0),        # v2:  34 bytes
    (15, 1, 55, 0, 0),        # v3:  55 bytes
    (20, 1, 80, 0, 0),        # v4:  80 bytes
    (26, 1, 108, 0, 0),       # v5: 108 bytes
    (18, 2, 68, 0, 0),        # v6: 136 bytes
    (20, 2, 78, 0, 0),        # v7: 156 bytes
    (24, 2, 97, 0, 0),        # v8: 194 bytes
    (30, 2, 116, 0, 0),       # v9: 232 bytes
    (18, 2, 68, 2, 69),       # v10: 274 bytes
]

_ALIGNMENT_POS: List[List[int]] = [
    [],
    [],
    [6, 18],
    [6, 22],
    [6, 26],
    [6, 30],
    [6, 34],
    [6, 22, 38],
    [6, 24, 42],
    [6, 26, 46],
    [6, 28, 50],
]


def _gf_mul(x: int, y: int) -> int:
    z = 0
    for i in range(7, -1, -1):
        z = (z << 1) ^ ((z >> 7) * 0x11D)
        z ^= ((y >> i) & 1) * x
    return z


def _rs_divisor(degree: int) -> List[int]:
    result = [0] * (degree - 1) + [1]
    root = 1
    for _ in range(degree):
        for j in range(degree):
            result[j] = _gf_mul(result[j], root)
            if j + 1 < degree:
                result[j] ^= result[j + 1]
        root = _gf_mul(root, 0x02)
    return result


def _rs_remainder(data: List[int], degree: int) -> List[int]:
    divisor = _rs_divisor(degree)
    result = [0] * degree
    for b in data:
        factor = b ^ result.pop(0)
        result.append(0)
        for i in range(degree):
            result[i] ^= _gf_mul(divisor[i], factor)
    return result


def _encode_data_codewords(payload: bytes) -> Tuple[int, List[int]]:
    length = len(payload)
    version = 0
    for v in range(1, len(_VERSION_SPECS)):
        ec_cw, g1_blocks, g1_data, g2_blocks, g2_data = _VERSION_SPECS[v]
        total_data = g1_blocks * g1_data + g2_blocks * g2_data
        header_bytes = 2 if v <= 9 else 3
        if length + header_bytes <= total_data:
            version = v
            break
    if version == 0:
        raise ValueError("Payload too long for QR version 1-10")

    ec_cw, g1_blocks, g1_data, g2_blocks, g2_data = _VERSION_SPECS[version]
    total_data = g1_blocks * g1_data + g2_blocks * g2_data

    bits: List[int] = []

    def append_bits(val: int, count: int) -> None:
        for i in range(count - 1, -1, -1):
            bits.append((val >> i) & 1)

    # Byte mode indicator = 0100
    append_bits(0b0100, 4)
    append_bits(length, 8 if version <= 9 else 16)
    for b in payload:
        append_bits(b, 8)

    capacity_bits = total_data * 8
    append_bits(0, min(4, capacity_bits - len(bits)))
    while len(bits) % 8 != 0:
        bits.append(0)

    data_bytes: List[int] = []
    for i in range(0, len(bits), 8):
        byte = 0
        for bit in bits[i : i + 8]:
            byte = (byte << 1) | bit
        data_bytes.append(byte)

    pad_bytes = [0xEC, 0x11]
    idx = 0
    while len(data_bytes) < total_data:
        data_bytes.append(pad_bytes[idx % 2])
        idx += 1

    # Split into blocks and compute Reed-Solomon EC codewords
    blocks_data: List[List[int]] = []
    blocks_ec: List[List[int]] = []
    pos = 0
    for _ in range(g1_blocks):
        blk = data_bytes[pos : pos + g1_data]
        pos += g1_data
        blocks_data.append(blk)
        blocks_ec.append(_rs_remainder(blk, ec_cw))
    for _ in range(g2_blocks):
        blk = data_bytes[pos : pos + g2_data]
        pos += g2_data
        blocks_data.append(blk)
        blocks_ec.append(_rs_remainder(blk, ec_cw))

    interleaved: List[int] = []
    max_data_len = max(g1_data, g2_data)
    for i in range(max_data_len):
        for blk in blocks_data:
            if i < len(blk):
                interleaved.append(blk[i])
    for i in range(ec_cw):
        for ec_blk in blocks_ec:
            interleaved.append(ec_blk[i])

    return version, interleaved


def build_qr_matrix(text: str) -> List[List[bool]]:
    payload = text.encode("utf-8")
    version, codewords = _encode_data_codewords(payload)
    size = version * 4 + 17
    modules = [[False] * size for _ in range(size)]
    is_func = [[False] * size for _ in range(size)]

    def set_func(r: int, c: int, val: bool) -> None:
        if 0 <= r < size and 0 <= c < size:
            modules[r][c] = val
            is_func[r][c] = True

    def draw_finder(r0: int, c0: int) -> None:
        for dr in range(-1, 8):
            for dc in range(-1, 8):
                rr, cc = r0 + dr, c0 + dc
                if 0 <= rr < size and 0 <= cc < size:
                    val = (
                        (0 <= dr <= 6 and (dc in (0, 6)))
                        or (0 <= dc <= 6 and (dr in (0, 6)))
                        or (2 <= dr <= 4 and 2 <= dc <= 4)
                    )
                    set_func(rr, cc, val)

    draw_finder(0, 0)
    draw_finder(0, size - 7)
    draw_finder(size - 7, 0)

    # Timing patterns
    for i in range(8, size - 8):
        set_func(6, i, i % 2 == 0)
        set_func(i, 6, i % 2 == 0)

    # Alignment patterns
    align = _ALIGNMENT_POS[version]
    for r in align:
        for c in align:
            if (r == 6 and c == 6) or (r == 6 and c == size - 7) or (r == size - 7 and c == 6):
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    val = max(abs(dr), abs(dc)) in (0, 2)
                    set_func(r + dr, c + dc, val)

    # Reserve format info areas & dark module
    for i in range(9):
        if i != 6:
            set_func(8, i, False)
            set_func(i, 8, False)
    for i in range(8):
        set_func(8, size - 1 - i, False)
        set_func(size - 1 - i, 8, False)
    set_func(size - 8, 8, True)

    if version >= 7:
        rem = version
        for _ in range(12):
            rem = (rem << 1) ^ ((rem >> 11) * 0x1F25)
        vbits = (version << 12) | rem
        for i in range(18):
            bit = ((vbits >> i) & 1) == 1
            a, b = size - 11 + (i % 3), i // 3
            set_func(a, b, bit)
            set_func(b, a, bit)

    # Place data bits
    data_bits: List[int] = []
    for cw in codewords:
        for i in range(7, -1, -1):
            data_bits.append((cw >> i) & 1)

    bit_idx = 0
    col = size - 1
    upward = True
    while col > 0:
        if col == 6:
            col -= 1
        rows = range(size - 1, -1, -1) if upward else range(size)
        for r in rows:
            for dc in (0, -1):
                c = col + dc
                if not is_func[r][c]:
                    bit = data_bits[bit_idx] if bit_idx < len(data_bits) else 0
                    bit_idx += 1
                    # Apply mask 0: (r + c) % 2 == 0
                    if (r + c) % 2 == 0:
                        bit ^= 1
                    modules[r][c] = bit == 1
        upward = not upward
        col -= 2

    # Format information for ECC Level L (01) + Mask 0 (000) -> data = 0b01000
    fmt_data = (0b01 << 3) | 0b000
    rem = fmt_data
    for _ in range(10):
        rem = (rem << 1) ^ ((rem >> 9) * 0x537)
    fmt_bits = ((fmt_data << 10) | rem) ^ 0x5412

    for i in range(6):
        set_func(8, i, ((fmt_bits >> i) & 1) == 1)
    set_func(8, 7, ((fmt_bits >> 6) & 1) == 1)
    set_func(8, 8, ((fmt_bits >> 7) & 1) == 1)
    set_func(7, 8, ((fmt_bits >> 8) & 1) == 1)
    for i in range(9, 15):
        set_func(14 - i, 8, ((fmt_bits >> i) & 1) == 1)

    for i in range(8):
        set_func(size - 1 - i, 8, ((fmt_bits >> i) & 1) == 1)
    for i in range(8, 15):
        set_func(8, size - 15 + i, ((fmt_bits >> i) & 1) == 1)

    return modules


def generate_qr_svg(text: str, border: int = 4, scale: int = 6) -> str:
    """Render an ISO/IEC 18004 QR Code as a self-contained SVG string."""
    matrix = build_qr_matrix(text)
    n = len(matrix)
    total = n + border * 2
    dim = total * scale
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {total} {total}" '
        f'width="{dim}" height="{dim}" shape-rendering="crispEdges" role="img" '
        f'aria-label="QR Code for {html.escape(text)}">',
        f'<rect width="100%" height="100%" fill="#ffffff"/>',
    ]
    path_d: List[str] = []
    for r, row in enumerate(matrix):
        for c, val in enumerate(row):
            if val:
                x = c + border
                y = r + border
                path_d.append(f"M{x},{y}h1v1h-1z")
    parts.append(f'<path d="{"".join(path_d)}" fill="#000000"/>')
    parts.append("</svg>")
    return "\n".join(parts)
