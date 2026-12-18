#!/usr/bin/env python3
"""Cloud lamp back plate with an ESP32-C3 Super Mini holder, USB-C opening and LED strip clips.

The board stands upright on the inside face of the back plate. Its USB-C
receptacle points straight down into a slot that goes through the plate, so a
cable plugs in from the back of the lamp. A full grooved rail holds the long
edge without wires; on the wire side only a back post and a short top segment
touch the board, leaving the soldered pads and wires free. Snap hooks on both
rails keep the board in place when the cable is pushed in. Zip-tie bridges
give strain relief for the wires and hold the JST connector. Low clips hold
a WS2812B strip flat on the plate by its edges (LEDs facing the cloud front).

Coordinates (same as the original part, mm):
  z = 0  outside face of the back plate (lies on the print bed)
  z = BASE_T  inside face (lamp interior); the 5 mm lip that slides into the
              cloud shell also points to +z
  y = -65.84  flat bottom edge of the cloud (the lamp stands on it)

Usage:
  python make_back_plate.py                       # uses back_plate_original.stl next to this file
  python make_back_plate.py --src-3mf Cloud_lamp_v2.3mf   # extract back plate from the Bambu 3MF
  python make_back_plate.py --no-preview          # skip PNG renders

Requires: numpy, trimesh, manifold3d, shapely, rtree, lxml (3MF input only), matplotlib (previews only).
"""

import argparse
import os
import zipfile

import numpy as np
import shapely
import shapely.affinity
import trimesh
import manifold3d as mf

# ---------------------------------------------------------------------------
# Parameters (mm). Measure your board and adjust before printing.
# ---------------------------------------------------------------------------
# ESP32-C3 Super Mini
BOARD_W = 18.0          # PCB width (short edge, the one with the USB-C)
BOARD_L = 22.52         # PCB length (long edges carry the 2 x 8 pins)
PCB_T = 1.0             # PCB thickness
USB_W = 8.94            # USB-C receptacle width
USB_H = 3.26            # USB-C receptacle height (sits on the component side)
USB_LEN = 7.35          # receptacle length (preview dummy only)
USB_OVERHANG = 0.8      # how far the receptacle mouth sticks out past the PCB edge
USB_Y_GAP = 0.0         # gap between PCB top face and receptacle underside

# Fit
CLEAR = 0.3             # clearance per side around the PCB outline (width / length)
PCB_T_CLEAR = 0.25      # clearance per face in the rail grooves
GROOVE_ENGAGE = 0.6     # how far the groove walls overlap the PCB faces (pads start ~0.6 mm in)

# Soldered wires (5V, GND, data) on ONE long edge.
# WIRE_SIDE is seen looking at the component side with the USB-C pointing down
# (the way the board lies in the photo): "left" or "right".
WIRE_SIDE = "left"
WIRE_GAP_START = 0.0    # wire-side opening, measured from the USB-C end of the PCB ...
WIRE_GAP_END = 14.5     # ... to here. Pins sit at ~1.7 + n * 2.54 mm from the USB end.
WIRE_D = 1.8            # wire diameter incl. insulation (preview + routing only)
BLOB_H = 3.0            # solder blob height above the PCB faces (both faces kept free)
WIRE_POST_FACE = 0.0    # wire-side back post front face, measured from the PCB back face
                        # toward the back (0 = flush with the PCB back face)
WIRE_POST_DEPTH = 4.5   # wire-side back post depth (y) behind its front face
WIRE_POST_T = 2.2       # wire-side back post thickness (x), outside the PCB edge

# USB-C openings (centered on the receptacle)
USB_SLOT_W = 9.5        # inner slot that locates the receptacle
USB_SLOT_H = 3.8
USB_SLOT_R = 1.2        # slot corner radius
PLUG_W = 12.5           # outer recess for the cable overmold (stadium)
PLUG_H = 7.0

# Holder geometry
BOSS_H = 2.0            # extra thickness under the board (base plate is only 1.5 mm)
BOSS_MARGIN = 1.2       # boss material around rails / recess
RAIL_WALL = 1.4         # groove side wall thickness
RAIL_BACK = 1.6         # rail thickness behind the groove bottom
HOOK_ENGAGE = 0.8       # how far the snap hook reaches over the PCB top edge
HOOK_T = 1.0            # hook vertical land under the lead-in
HOOK_LEADIN = 1.6       # lead-in ramp height
BRIDGE_LAYER = 0.2      # layer height used for the stepped bridge over the recess

# Zip-tie bridges (strain relief next to the board, and under the JST connector)
TIE_SLOT_W = 4.0        # tunnel width (fits zip ties up to ~3.6 mm)
TIE_SLOT_H = 2.0        # tunnel height
TIE_LEN = 5.0           # bridge length along the tunnel
TIE_WALL = 2.0
TIE_ROOF = 1.2
TIE_GAP = 5.0           # distance from the boss edge to the strain-relief bridge

# JST-SM inline connector (mated), lies flat in a cradle with a zip-tie tunnel under it
JST_ENABLE = True
JST_W = 10.0
JST_H = 7.0
JST_L = 30.0
JST_CLR = 0.5
JST_WALL = 1.6
JST_WALL_H = 3.5        # side wall height above the cradle floor
JST_POS = (40.0, -42.0)  # cradle center (x, y); flips with the wire side
JST_ALONG_Y = False     # connector axis along y (True) or x (False)

# LED strip (WS2812B, 60 LED/m -> 16.67 mm pitch)
STRIP_MODE = "flat"     # "flat": lies on the plate, LEDs face the cloud front (diffuse)
                        # "edge": stands on its edge, LEDs face sideways (more indirect)
STRIP_W = 10.0          # strip width
STRIP_CLR = 0.3         # clearance per side
STRIP_H = 3.5           # max strip height incl. LED / silicone ("flat": space under the clip lips)
STRIP_T = 3.0           # strip thickness incl. LEDs ("edge" mode slot width)
STRIP_LEN = 190.0       # measured: LED strip without wires
STRIP_PITCH = 16.67
STRIP_CENTER = (-5.0, -22.0)  # center of the main run
STRIP_INPUT_END = None  # strip input (wires, end cap) at +x (1) or -x (-1); None = wire side
STRIP_CAP_LEN = 12.0    # heat-shrink end cap at the input end (kept free of clips)
CLIP_PITCH = 27.0       # clip spacing along a row
CLIP_LEN = 6.0          # clip length along the strip
CLIP_POST_T = 1.6       # clip post thickness
CLIP_LIP = 1.0          # how far the lip reaches over the strip edge
CLIP_LIP_T = 1.2        # lip thickness
EDGE_SLOT_H = 5.0       # "edge" mode: slot wall height
CLIP_ROWS_Y = [-22.0, 5.0, 32.0]  # rows for extra clips (zig-zag / longer strips later)
CLIP_EDGE_MARGIN = 5.0  # min distance of any clip from the inner face of the lip
KEEPOUT_MARGIN = 3.0    # min distance of extra clips from holder, wires, JST

# Placement on the plate: center of the board (x) and PCB mid-plane (y)
POS_X = 0.0
POS_Y = -50.0

# Source part (object 13 / part 11 in Cloud_lamp_v2.3mf): component offset
SRC_OBJECT_FILE = "3D/Objects/object_2.model"
SRC_MESH_ID = "11"
SRC_OFFSET = (-0.19999, 0.0, 3.25)

HERE = os.path.dirname(os.path.abspath(__file__))

# ---------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------
def load_from_3mf(path):
    from lxml import etree
    ns = {"m": "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"}
    with zipfile.ZipFile(path) as z:
        data = z.read(SRC_OBJECT_FILE)
    parser = etree.XMLParser(resolve_entities=False, no_network=True, huge_tree=True)
    root = etree.fromstring(data, parser)
    for o in root.iterfind(".//m:object", ns):
        if o.get("id") != SRC_MESH_ID:
            continue
        mesh = o.find("m:mesh", ns)
        v = np.array([[float(p.get(k)) for k in "xyz"] for p in mesh.iterfind("m:vertices/m:vertex", ns)])
        f = np.array([[int(t.get(k)) for k in ("v1", "v2", "v3")] for t in mesh.iterfind("m:triangles/m:triangle", ns)])
        m = trimesh.Trimesh(v, f, process=True)
        m.apply_translation(SRC_OFFSET)
        return m
    raise SystemExit(f"mesh {SRC_MESH_ID} not found in {path}")


def to_manifold(tm):
    mesh = mf.Mesh(vert_properties=np.asarray(tm.vertices, dtype=np.float32),
                   tri_verts=np.asarray(tm.faces, dtype=np.uint32))
    m = mf.Manifold(mesh)
    if m.status() != mf.Error.NoError:
        raise SystemExit(f"input mesh is not manifold: {m.status()}")
    return m


def to_trimesh(m):
    mesh = m.to_mesh()
    return trimesh.Trimesh(np.asarray(mesh.vert_properties)[:, :3], np.asarray(mesh.tri_verts), process=True)


# ---------------------------------------------------------------------------
# Primitives
# ---------------------------------------------------------------------------
def box(x0, x1, y0, y1, z0, z1):
    return mf.Manifold.cube([x1 - x0, y1 - y0, z1 - z0]).translate([x0, y0, z0])


def rounded_rect(w, h, r, cx, cy, z0, z1, seg=48):
    r = min(r, w / 2, h / 2)
    c = mf.CrossSection.circle(r, seg)
    pts = [(cx + sx * (w / 2 - r), cy + sy * (h / 2 - r)) for sx in (-1, 1) for sy in (-1, 1)]
    cs = mf.CrossSection.batch_hull([c.translate(p) for p in pts])
    return cs.extrude(z1 - z0).translate([0, 0, z0])


def stadium(w, h, cx, cy, z0, z1):
    return rounded_rect(w, h, min(w, h) / 2, cx, cy, z0, z1)


# ---------------------------------------------------------------------------
# Holder
# ---------------------------------------------------------------------------
def merge_lip(tm, base_t):
    """The source has the lip as a separate shell that only touches the base at z = base_t.
    Sink the lip's bottom 0.1 mm into the base so the union becomes one solid body."""
    bodies = tm.split(only_watertight=False)
    out = []
    for b in bodies:
        b = b.copy()
        if b.bounds[0][2] >= base_t - 1e-3:
            v = b.vertices.copy()
            v[np.abs(v[:, 2] - base_t) < 1e-3, 2] = base_t - 0.1
            b = trimesh.Trimesh(v, b.faces, process=True)
        out.append(to_manifold(b))
    return mf.Manifold.batch_boolean(out, mf.OpType.Add)


def detect_base_thickness(tm):
    """Thickness of the flat back wall = first z where the cross-section shrinks to the lip ring."""
    full = tm.section([0, 0, 1], [0, 0, 0.05]).to_2D(to_2D=np.eye(4))[0].area
    for z in np.arange(0.1, 6.0, 0.05):
        s = tm.section([0, 0, 1], [0, 0, z])
        if s is None:
            break
        if s.to_2D(to_2D=np.eye(4))[0].area < 0.5 * full:
            # vertices are exact: snap to the nearest vertex z below
            zs = np.unique(np.round(tm.vertices[:, 2], 4))
            return float(zs[zs < z].max())
    raise SystemExit("could not detect base thickness")



def hull(points):
    return mf.Manifold.hull_points(np.asarray(points, dtype=float))


def prism_yz(profile, x0, x1):
    """Convex prism from a (y, z) profile, extruded from x0 to x1."""
    return hull([(x, y, z) for x in (x0, x1) for y, z in profile])


def wire_sign():
    # Component side faces +y. Looking at it (from +y) with the USB-C down, "left" is +x.
    if WIRE_SIDE not in ("left", "right"):
        raise SystemExit("WIRE_SIDE must be 'left' or 'right'")
    return 1 if WIRE_SIDE == "left" else -1


def tie_bridge(cx, cy, z0, axis):
    """Zip-tie bridge. axis = 'x' or 'y': direction the zip tie passes through the tunnel."""
    half_w = TIE_SLOT_W / 2 + TIE_WALL
    z1 = z0 + TIE_SLOT_H + TIE_ROOF
    if axis == "y":
        b = box(cx - half_w, cx + half_w, cy - TIE_LEN / 2, cy + TIE_LEN / 2, z0 - 0.5, z1)
        b = b - box(cx - TIE_SLOT_W / 2, cx + TIE_SLOT_W / 2, cy - TIE_LEN, cy + TIE_LEN, z0 - 0.01, z0 + TIE_SLOT_H)
    else:
        b = box(cx - TIE_LEN / 2, cx + TIE_LEN / 2, cy - half_w, cy + half_w, z0 - 0.5, z1)
        b = b - box(cx - TIE_LEN, cx + TIE_LEN, cy - TIE_SLOT_W / 2, cy + TIE_SLOT_W / 2, z0 - 0.01, z0 + TIE_SLOT_H)
    return b


# ---------------------------------------------------------------------------
# ESP32 holder (local coordinates: board center x = 0, PCB mid-plane y = 0,
# component side +y, wire side +x; mirrored afterwards for WIRE_SIDE = "right")
# ---------------------------------------------------------------------------
def holder_local(base_t):
    ledge = base_t + BOSS_H                       # PCB bottom edge rests here
    mouth = ledge - USB_OVERHANG                  # receptacle mouth = top of the overmold recess
    usb_cy = PCB_T / 2 + USB_Y_GAP + USB_H / 2    # receptacle center (y)

    gx = BOARD_W / 2 + CLEAR                      # groove bottom |x|
    gy = PCB_T / 2 + PCB_T_CLEAR                  # groove half width
    wall_in = BOARD_W / 2 - GROOVE_ENGAGE         # inner edge of the groove walls |x|
    rail_out = gx + RAIL_BACK
    rail_y = gy + RAIL_WALL
    hook_z = ledge + BOARD_L + CLEAR              # underside of the snap hook
    hook_tip = BOARD_W / 2 - HOOK_ENGAGE
    top = hook_z + HOOK_T + HOOK_LEADIN
    gap_z0 = ledge + WIRE_GAP_START
    gap_z1 = ledge + WIRE_GAP_END

    add, cut = [], []

    post_front = -PCB_T / 2 - WIRE_POST_FACE
    post_back = post_front - WIRE_POST_DEPTH
    post_out = gx + WIRE_POST_T

    # Boss under the board
    by0 = min(-rail_y, post_back, usb_cy - PLUG_H / 2) - BOSS_MARGIN
    by1 = max(rail_y, usb_cy + PLUG_H / 2) + BOSS_MARGIN
    bx = max(post_out, PLUG_W / 2) + BOSS_MARGIN
    add.append(box(-bx, bx, by0, by1, base_t - 0.5, ledge))

    groove = box(wall_in - 1, gx, -gy, gy, ledge, hook_z + 1)

    def hook():
        pts = []
        for y in (-rail_y, rail_y):
            pts += [(hook_tip, y, hook_z), (rail_out, y, hook_z),
                    (hook_tip, y, hook_z + HOOK_T), (gx + 0.2, y, top), (rail_out, y, top)]
        return hull(pts)

    # Plain side (-x): full grooved rail + hook
    plain = box(wall_in, rail_out, -rail_y, rail_y, ledge - 0.5, hook_z) - groove
    add.append((plain + hook()).mirror([1, 0, 0]))

    # Wire side (+x): back post outside the PCB edge, short top segment, hook.
    # The post stands outside the PCB edge (x > gx) and behind the PCB back face, so neither
    # the wires (leaving on the component side) nor back-side blobs (x < gx) can touch it.
    post = box(gx, post_out, post_back, post_front, ledge - 0.5, top)
    # top segment: underside rises at 45 deg from the post toward +y, so it prints without support
    seg = prism_yz([(-rail_y, gap_z1), (post_front, gap_z1), (rail_y, gap_z1 + rail_y - post_front),
                    (rail_y, hook_z), (-rail_y, hook_z)], wall_in, rail_out) - groove
    wire_side = post + seg + hook()
    if WIRE_GAP_START > 0:  # optional short rail below the wires
        low = box(wall_in, rail_out, -rail_y, rail_y, ledge - 0.5, gap_z0) - groove
        wire_side = wire_side + low
    add.append(wire_side)

    # Strain relief: zip-tie bridge beside the wire side, tie runs along y around the wires
    tie_cx = bx + TIE_GAP + TIE_SLOT_W / 2 + TIE_WALL
    add.append(tie_bridge(tie_cx, 0.0, base_t, "y"))

    # USB-C: overmold recess from outside, stepped bridge, receptacle slot
    cut.append(stadium(PLUG_W, PLUG_H, 0, usb_cy, -1, mouth))
    strip = stadium(PLUG_W, PLUG_H, 0, usb_cy, mouth - 0.01, mouth + BRIDGE_LAYER) ^ \
        box(-USB_SLOT_W / 2, USB_SLOT_W / 2, -50, 50, -50, 50)
    cut.append(strip)
    cut.append(rounded_rect(USB_SLOT_W, USB_SLOT_H, USB_SLOT_R, 0, usb_cy, mouth - 0.01, ledge + 1))

    info = dict(ledge=ledge, mouth=mouth, top=top, usb_cy=usb_cy, hook_z=hook_z,
                boss=(-bx, bx, by0, by1), tie_cx=tie_cx, gap_z1=gap_z1, rail_out=rail_out, rail_y=rail_y)
    return add, cut, info


def place(m, s):
    """Local holder coordinates -> plate coordinates (mirror for the right wire side)."""
    if s < 0:
        m = m.mirror([1, 0, 0])
    return m.translate([POS_X, POS_Y, 0])


def to_global_xy(x, y, s):
    return POS_X + s * x, POS_Y + y


# ---------------------------------------------------------------------------
# JST cradle
# ---------------------------------------------------------------------------
def jst_center(s):
    return POS_X + s * (JST_POS[0] - POS_X), JST_POS[1]


def jst_cradle(base_t, s):
    cx, cy = jst_center(s)
    iw = JST_W + 2 * JST_CLR
    ow = iw + 2 * JST_WALL
    floor = base_t + TIE_SLOT_H + TIE_ROOF
    # built along y, rotated afterwards if needed
    body = box(-ow / 2, ow / 2, -JST_L / 2, JST_L / 2, base_t - 0.5, floor + JST_WALL_H)
    body = body - box(-iw / 2, iw / 2, -JST_L, JST_L, floor, floor + 50)
    # zip-tie tunnel across the cradle, under the floor
    body = body - box(-ow, ow, -TIE_SLOT_W / 2, TIE_SLOT_W / 2, base_t - 0.01, base_t + TIE_SLOT_H)
    if not JST_ALONG_Y:
        body = body.rotate([0, 0, 90])
    fp = shapely.box(-ow / 2, -JST_L / 2, ow / 2, JST_L / 2)
    if not JST_ALONG_Y:
        fp = shapely.affinity.rotate(fp, 90, origin=(0, 0))
    return body.translate([cx, cy, 0]), shapely.affinity.translate(fp, cx, cy), floor


# ---------------------------------------------------------------------------
# LED strip clips (rows along x)
# ---------------------------------------------------------------------------
def clip(cx, cy, base_t):
    L = CLIP_LEN
    parts = []
    if STRIP_MODE == "flat":
        y_in = STRIP_W / 2 + STRIP_CLR
        y_out = y_in + CLIP_POST_T
        z_lip = base_t + STRIP_H
        z_top = z_lip + CLIP_LIP_T
        y_tip = y_in - CLIP_LIP
        for sgn in (-1, 1):
            post = box(-L / 2, L / 2, y_in, y_out, base_t - 0.5, z_top)
            lip = prism_yz([(y_tip, z_lip), (y_out, z_lip), (y_out, z_top), (y_in, z_top),
                            (y_tip, z_lip + 0.4)], -L / 2, L / 2)
            p = post + lip
            if sgn < 0:
                p = p.mirror([0, 1, 0])
            parts.append(p)
        half = y_out
    elif STRIP_MODE == "edge":
        y_in = STRIP_T / 2 + STRIP_CLR
        y_out = y_in + CLIP_POST_T
        for sgn in (-1, 1):
            w = box(-L / 2, L / 2, y_in, y_out, base_t - 0.5, base_t + EDGE_SLOT_H)
            parts.append(w if sgn > 0 else w.mirror([0, 1, 0]))
        half = y_out
    else:
        raise SystemExit("STRIP_MODE must be 'flat' or 'edge'")
    m = mf.Manifold.batch_boolean(parts, mf.OpType.Add).translate([cx, cy, 0])
    return m, shapely.box(cx - L / 2, cy - half, cx + L / 2, cy + half)


def strip_input_sign(s):
    return s if STRIP_INPUT_END is None else STRIP_INPUT_END


def clip_positions(inner, keepouts, s):
    """Main-run clips (always) plus extra clips on CLIP_ROWS_Y that fit and stay clear of everything."""
    sx, sy = STRIP_CENTER
    n = int(np.ceil(STRIP_LEN / CLIP_PITCH))
    main = [(sx + (i - (n - 1) / 2) * CLIP_PITCH, sy) for i in range(n)]
    zone = inner.buffer(-CLIP_EDGE_MARGIN)
    ins = strip_input_sign(s)
    x_end = sx + ins * STRIP_LEN / 2
    x_cap = sx + ins * (STRIP_LEN / 2 + STRIP_CAP_LEN + 5)
    cap = shapely.box(min(x_end, x_cap), sy - STRIP_W, max(x_end, x_cap), sy + STRIP_W)
    ko = shapely.unary_union(keepouts + [cap]).buffer(KEEPOUT_MARGIN)
    extra = []
    offset = main[0][0] % CLIP_PITCH
    for ry in CLIP_ROWS_Y:
        for k in range(-10, 11):
            x = offset + k * CLIP_PITCH
            if any(abs(x - mx) < 1e-6 and abs(ry - my) < 1e-6 for mx, my in main):
                continue
            if ry == sy and (abs(x - sx) < STRIP_LEN / 2):
                continue
            half = (STRIP_W / 2 + STRIP_CLR + CLIP_POST_T) if STRIP_MODE == "flat" else (STRIP_T / 2 + STRIP_CLR + CLIP_POST_T)
            fp = shapely.box(x - CLIP_LEN / 2, ry - half, x + CLIP_LEN / 2, ry + half)
            # a strip needs room beside the clip too: check the strip band around it
            band = shapely.box(x - CLIP_LEN / 2 - 3, ry - STRIP_W / 2 - 1, x + CLIP_LEN / 2 + 3, ry + STRIP_W / 2 + 1)
            if zone.contains(fp) and not ko.intersects(fp.union(band)):
                extra.append((x, ry))
    # a row needs at least 2 clips to be useful (the main row already has the strip's clips)
    extra = [(x, y) for x, y in extra if y == sy or sum(1 for _, yy in extra if yy == y) >= 2]
    return main, extra


# ---------------------------------------------------------------------------
# Assembly
# ---------------------------------------------------------------------------
def build(plate_tm):
    base_t = detect_base_thickness(plate_tm)
    s = wire_sign()
    add_l, cut_l, info = holder_local(base_t)
    info["base_t"] = base_t
    info["s"] = s

    sec = plate_tm.section([0, 0, 1], [0, 0, base_t + 2]).to_2D(to_2D=np.eye(4))[0]
    ring = max(sec.polygons_full, key=lambda p: p.area)
    inner = shapely.Polygon(ring.interiors[0])
    info["inner"] = inner

    add = [place(m, s) for m in add_l]
    cut = [place(m, s) for m in cut_l]

    # keep-out footprints
    x0, x1, y0, y1 = info["boss"]
    hx = max(abs(x0), info["tie_cx"] + TIE_SLOT_W / 2 + TIE_WALL)
    hx0, hx1 = sorted([POS_X - s * abs(x0), POS_X + s * hx])
    holder_fp = shapely.box(hx0, POS_Y + y0, hx1, POS_Y + y1 + 4)
    keepouts = [holder_fp]
    info["holder_fp"] = holder_fp

    # wire path (board edge -> strain relief -> JST -> strip input)
    tie_x, tie_y = to_global_xy(info["tie_cx"], 0.0, s)
    path = [to_global_xy(BOARD_W / 2 + 1, 0.0, s), (tie_x, tie_y)]
    if JST_ENABLE:
        jm, jfp, jfloor = jst_cradle(base_t, s)
        add.append(jm)
        keepouts.append(jfp)
        jcx, jcy = jst_center(s)
        if JST_ALONG_Y:
            j_in, j_out = (jcx, jcy - JST_L / 2), (jcx, jcy + JST_L / 2)
        else:
            j_in, j_out = (jcx - s * JST_L / 2, jcy), (jcx + s * JST_L / 2, jcy)
        path += [(tie_x + s * 6, tie_y), (j_in[0], j_in[1] - 6 if JST_ALONG_Y else j_in[1]), j_in]
        info["jst"] = (jcx, jcy, jfloor, j_in, j_out)
    ins = strip_input_sign(s)
    strip_in = (STRIP_CENTER[0] + ins * (STRIP_LEN / 2 + STRIP_CAP_LEN), STRIP_CENTER[1])
    lead_path = [info["jst"][4], (info["jst"][4][0], info["jst"][4][1] + 5), strip_in] if JST_ENABLE else [path[-1], strip_in]
    keepouts.append(shapely.LineString(path).buffer(WIRE_D))
    keepouts.append(shapely.LineString(lead_path).buffer(WIRE_D))
    info["wire_path"], info["lead_path"], info["strip_in"] = path, lead_path, strip_in

    main, extra = clip_positions(inner, keepouts, s)
    info["clips_main"], info["clips_extra"] = main, extra
    for cx, cy in main + extra:
        add.append(clip(cx, cy, base_t)[0])

    plate = merge_lip(plate_tm, base_t)
    feats = mf.Manifold.batch_boolean(add, mf.OpType.Add)
    holes = mf.Manifold.batch_boolean(cut, mf.OpType.Add)
    result = (plate + feats) - holes
    return result, info


def tube(points, r, seg=10):
    pts = [np.asarray(p, float) for p in points]
    parts = []
    for a, b in zip(pts[:-1], pts[1:]):
        parts.append(mf.Manifold.batch_hull([mf.Manifold.sphere(r, seg).translate(a),
                                             mf.Manifold.sphere(r, seg).translate(b)]))
    return mf.Manifold.batch_boolean(parts, mf.OpType.Add)


def dummies(info):
    """Board, wires, connector and strip models for previews only (not part of the print)."""
    s, l, bt = info["s"], info["ledge"], info["base_t"]
    pcb = place(box(-BOARD_W / 2, BOARD_W / 2, -PCB_T / 2, PCB_T / 2, l, l + BOARD_L), s)
    usb = place(box(-USB_W / 2, USB_W / 2, PCB_T / 2 + USB_Y_GAP, PCB_T / 2 + USB_Y_GAP + USB_H,
                    info["mouth"], info["mouth"] + USB_LEN), s)
    # solder blobs on the wire side pads (pins 1, 2, 4 from the USB end), both faces
    blobs = []
    pin_x = BOARD_W / 2 - 1.38
    for n in (0, 1, 3):
        z = l + 1.7 + n * 2.54
        for yy in (PCB_T / 2 + BLOB_H / 2 - 0.3, -(PCB_T / 2 + BLOB_H / 2 - 0.6)):
            blobs.append(place(mf.Manifold.sphere(BLOB_H / 2 + 0.2, 12).translate([pin_x, yy, z]), s))
    blob = mf.Manifold.batch_boolean(blobs, mf.OpType.Add)
    # wires: from the pads sideways in the PCB plane (component side), down to the plate, along the path
    r = WIRE_D / 2
    wz = bt + r
    tie_top = bt + TIE_SLOT_H + TIE_ROOF + r
    wires = []
    for i, (n, dy) in enumerate(zip((0, 1, 3), (-WIRE_D, 0.0, WIRE_D))):
        z = l + 1.7 + n * 2.54
        px, py = to_global_xy(pin_x, PCB_T / 2 + r, s)
        ex, ey = to_global_xy(BOARD_W / 2 + 4, PCB_T / 2 + r, s)
        pts = [(px, py, z), (ex, ey, z), (ex + s * 1.5, POS_Y + dy, wz + 2.6)]
        tx, ty = info["wire_path"][1]
        pts += [(tx - s * 4, ty + dy, tie_top), (tx + s * 4, ty + dy, tie_top)]
        if "jst" in info:
            jcx, jcy, jfloor, j_in, j_out = info["jst"]
            pts += [(info["wire_path"][2][0], ty + dy, wz), (j_in[0] + dy, j_in[1] - 6, wz),
                    (j_in[0] + dy * 0.6, j_in[1], jfloor + JST_H / 2)]
            lp = info["lead_path"]
            pts2 = [(j_out[0] + dy * 0.6, j_out[1], jfloor + JST_H / 2), (lp[1][0] + dy, lp[1][1], wz),
                    (lp[2][0] + 2, lp[2][1] + dy, wz)]
            wires.append(tube(pts2, r))
        wires.append(tube(pts, r))
    wire = mf.Manifold.batch_boolean(wires, mf.OpType.Add)
    out = [(pcb, (0.25, 0.6, 0.3)), (usb, (0.72, 0.72, 0.78)), (blob, (0.85, 0.85, 0.85)),
           (wire, (0.85, 0.2, 0.2))]
    if "jst" in info:
        jcx, jcy, jfloor, *_ = info["jst"]
        if JST_ALONG_Y:
            j = box(jcx - JST_W / 2, jcx + JST_W / 2, jcy - JST_L / 2, jcy + JST_L / 2, jfloor, jfloor + JST_H)
        else:
            j = box(jcx - JST_L / 2, jcx + JST_L / 2, jcy - JST_W / 2, jcy + JST_W / 2, jfloor, jfloor + JST_H)
        out.append((j, (0.12, 0.12, 0.12)))
    # strip
    sx, sy = STRIP_CENTER
    ins = strip_input_sign(s)
    if STRIP_MODE == "flat":
        tape = box(sx - STRIP_LEN / 2, sx + STRIP_LEN / 2, sy - STRIP_W / 2, sy + STRIP_W / 2, bt, bt + 0.4)
        leds = [box(sx + (i - 2.5) * STRIP_PITCH - 2.5, sx + (i - 2.5) * STRIP_PITCH + 2.5, sy - 2.5, sy + 2.5,
                    bt + 0.4, bt + 2.0) for i in range(6)]
        capx = sorted([sx + ins * STRIP_LEN / 2, sx + ins * (STRIP_LEN / 2 + STRIP_CAP_LEN)])
        cap = box(capx[0], capx[1], sy - STRIP_W / 2 - 0.5, sy + STRIP_W / 2 + 0.5, bt, bt + 3.0)
    else:
        tape = box(sx - STRIP_LEN / 2, sx + STRIP_LEN / 2, sy - 0.2, sy + 0.2, bt, bt + STRIP_W)
        leds = [box(sx + (i - 2.5) * STRIP_PITCH - 2.5, sx + (i - 2.5) * STRIP_PITCH + 2.5, sy + 0.2, sy + 1.8,
                    bt + STRIP_W / 2 - 2.5, bt + STRIP_W / 2 + 2.5) for i in range(6)]
        capx = sorted([sx + ins * STRIP_LEN / 2, sx + ins * (STRIP_LEN / 2 + STRIP_CAP_LEN)])
        cap = box(capx[0], capx[1], sy - 1.5, sy + 1.5, bt, bt + STRIP_W + 1)
    out.append((tape + cap, (0.1, 0.1, 0.12)))
    out.append((mf.Manifold.batch_boolean(leds, mf.OpType.Add), (1.0, 0.95, 0.7)))
    return out


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------
def check(tm, info):
    print(f"base (back wall) thickness: {info['base_t']:.2f} mm")
    print(f"PCB rests at z = {info['ledge']:.2f}, receptacle mouth / recess top at z = {info['mouth']:.2f}")
    print(f"holder top at z = {info['top']:.2f}; wire side = {WIRE_SIDE} (x sign {info['s']:+d}), "
          f"open from {WIRE_GAP_START} to {WIRE_GAP_END} mm above the PCB's USB end "
          f"(top segment starts at z = {info['gap_z1']:.2f})")
    print(f"watertight={tm.is_watertight} winding_consistent={tm.is_winding_consistent} "
          f"is_volume={tm.is_volume} euler={tm.euler_number} bodies={len(tm.split(only_watertight=False))}")
    inner = info["inner"]
    print(f"holder -> lip inner edge: {inner.exterior.distance(info['holder_fp']):.1f} mm")
    print(f"clips: {len(info['clips_main'])} main {[(round(x, 1), round(y, 1)) for x, y in info['clips_main']]}, "
          f"{len(info['clips_extra'])} extra {[(round(x, 1), round(y, 1)) for x, y in info['clips_extra']]}")
    if "jst" in info:
        print(f"JST cradle center: ({info['jst'][0]:.1f}, {info['jst'][1]:.1f}), floor z = {info['jst'][2]:.2f}")
    o = np.array([[POS_X, POS_Y + info["usb_cy"], -5.0]])
    hits, _, _ = tm.ray.intersects_location(o, np.array([[0, 0, 1.0]]))
    print("ray hits along USB axis (z):", np.round(np.sort(hits[:, 2]), 2) if len(hits) else "none")

def _camera(elev, azim):
    el, az = np.radians(elev), np.radians(azim)
    d = np.array([np.cos(el) * np.cos(az), np.cos(el) * np.sin(az), np.sin(el)])  # toward the camera
    right = np.cross([0, 0, 1.0], d)
    right /= np.linalg.norm(right)
    up = np.cross(d, right)
    return d, right, up


def render(m, path, elev, azim, crop=None, board=None, title="", size=(1000, 800)):
    """Small z-buffer rasterizer (orthographic, flat shading, depth-edge outlines)."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    d, right, up = _camera(elev, azim)
    light = d * 0.6 + up * 0.5 + right * 0.3
    light /= np.linalg.norm(light)
    W, H = size
    items = []
    for man, color in [(m, (0.95, 0.62, 0.25))] + (board or []):
        if crop is not None:
            man = man ^ box(*crop)
        t = to_trimesh(man)
        if len(t.faces):
            items.append((t, np.array(color)))
    allv = np.vstack([t.vertices for t, _ in items])
    P = np.c_[allv @ right, allv @ up]
    lo, hi = P.min(0), P.max(0)
    scale = 0.9 * min(W / (hi[0] - lo[0]), H / (hi[1] - lo[1]))
    off = np.array([W, H]) / 2 - scale * (lo + hi) / 2
    zbuf = np.full((H, W), -np.inf)
    img = np.ones((H, W, 3))
    ids = np.zeros((H, W), dtype=np.int64)
    fid = 0
    for t, color in items:
        sx = (t.vertices @ right) * scale + off[0]
        sy = H - ((t.vertices @ up) * scale + off[1])
        sz = t.vertices @ d
        shade = 0.3 + 0.7 * np.abs(t.face_normals @ light)
        for f, sh in zip(t.faces, shade):
            fid += 1
            x, y, z = sx[f], sy[f], sz[f]
            x0, x1 = max(int(np.floor(x.min())), 0), min(int(np.ceil(x.max())), W - 1)
            y0, y1 = max(int(np.floor(y.min())), 0), min(int(np.ceil(y.max())), H - 1)
            if x1 < x0 or y1 < y0:
                continue
            den = (y[1] - y[2]) * (x[0] - x[2]) + (x[2] - x[1]) * (y[0] - y[2])
            if abs(den) < 1e-12:
                continue
            gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
            a = ((y[1] - y[2]) * (gx - x[2]) + (x[2] - x[1]) * (gy - y[2])) / den
            b = ((y[2] - y[0]) * (gx - x[2]) + (x[0] - x[2]) * (gy - y[2])) / den
            c = 1 - a - b
            inside = (a >= -1e-6) & (b >= -1e-6) & (c >= -1e-6)
            if not inside.any():
                continue
            zz = a * z[0] + b * z[1] + c * z[2]
            sub = zbuf[y0:y1 + 1, x0:x1 + 1]
            upd = inside & (zz > sub)
            sub[upd] = zz[upd]
            img[y0:y1 + 1, x0:x1 + 1][upd] = color * sh
            ids[y0:y1 + 1, x0:x1 + 1][upd] = fid
    # outlines where depth jumps (silhouettes / steps)
    zb = np.where(np.isfinite(zbuf), zbuf, zbuf[np.isfinite(zbuf)].min() - 50)
    jump = np.zeros_like(zb, dtype=bool)
    thr = 0.6  # mm depth step
    jump[:, 1:] |= np.abs(np.diff(zb, axis=1)) > thr
    jump[1:, :] |= np.abs(np.diff(zb, axis=0)) > thr
    img[jump] *= 0.25
    fig = plt.figure(figsize=(W / 100, H / 100 + 0.4), dpi=100)
    ax = fig.add_axes([0, 0, 1, H / (H + 40)])
    ax.imshow(img)
    ax.axis("off")
    fig.suptitle(title, fontsize=11)
    fig.savefig(path)
    plt.close(fig)


def section_plot(tm, info, boards, path):
    """Cut at x = POS_X (through USB axis) and at y = USB center: shows the path from outside into the slot."""
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.patches import Polygon as MPoly

    fig, axs = plt.subplots(1, 2, figsize=(13, 6), dpi=110)
    cy = POS_Y + info["usb_cy"]
    for ax, (normal, origin, axes_idx, label) in zip(axs, [
        ([1, 0, 0], [POS_X, 0, 0], (1, 2), "section x = %.1f (y-z)" % POS_X),
        ([0, 1, 0], [0, cy, 0], (0, 2), "section y = %.2f through USB axis (x-z)" % cy),
    ]):
        for mesh, fc in [(tm, "#f29e40")] + [(to_trimesh(b), "#3a7d44") for b in boards]:
            s = mesh.section(normal, origin)
            if s is None:
                continue
            T = np.eye(4)[[axes_idx[0], axes_idx[1], 3 - axes_idx[0] - axes_idx[1], 3]]
            planar, _ = s.to_2D(to_2D=T)
            for poly in planar.polygons_full:
                ax.add_patch(MPoly(np.array(poly.exterior.coords), closed=True, fc=fc, ec="k", lw=0.5))
                for hole in poly.interiors:
                    ax.add_patch(MPoly(np.array(hole.coords), closed=True, fc="white", ec="k", lw=0.5))
        ax.set_aspect("equal")
        if axes_idx[0] == 1:
            ax.set_xlim(POS_Y - 18, POS_Y + 20)
        else:
            ax.set_xlim(POS_X - 18, POS_X + 18)
        ax.set_ylim(-2, info["top"] + 3)
        ax.axhline(0, color="gray", lw=0.5, ls="--")
        ax.set_title(label + "\n(orange = plate, green = board dummy, z=0 is the outside face)")
        ax.grid(alpha=0.3)
    fig.tight_layout()
    fig.savefig(path)
    plt.close(fig)




def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src-3mf", help="Cloud_lamp_v2.3mf (Bambu Studio) to take the back plate from")
    ap.add_argument("--base-stl", default=os.path.join(HERE, "back_plate_original.stl"))
    ap.add_argument("--out", default=HERE)
    ap.add_argument("--no-preview", action="store_true")
    a = ap.parse_args()

    if a.src_3mf:
        plate_tm = load_from_3mf(a.src_3mf)
        plate_tm.export(os.path.join(a.out, "back_plate_original.stl"))
    else:
        plate_tm = trimesh.load(a.base_stl, process=True)

    result, info = build(plate_tm)
    tm = to_trimesh(result)
    stl = os.path.join(a.out, "back_plate_esp32c3.stl")
    tm.export(stl)
    tm.export(os.path.join(a.out, "back_plate_esp32c3.3mf"))
    print("wrote", stl)
    check(tm, info)

    if a.no_preview:
        return
    pv = os.path.join(a.out, "preview")
    os.makedirs(pv, exist_ok=True)
    for f in os.listdir(pv):
        if f.endswith(".png"):
            os.remove(os.path.join(pv, f))
    dm = dummies(info)
    pcb, usb, blob, wire = dm[0], dm[1], dm[2], dm[3]
    s = info["s"]
    cx, cy = POS_X, POS_Y
    crop = (cx - 22, cx + 22, cy - 14, cy + 22, -1, info["top"] + 2)
    crop_w = tuple(sorted([cx - s * 16, cx + s * 30])) + (cy - 14, cy + 16, -1, info["top"] + 2)
    render(result, os.path.join(pv, "holder_front.png"), 30, -55 if s > 0 else -125, crop,
           title="ESP32 holder without board (front / component side)")
    render(result, os.path.join(pv, "holder_wire_side.png"), 25, 20 if s > 0 else 160, crop_w,
           title=f"ESP32 holder, wire side ({WIRE_SIDE}): back post + top segment, wires pass in front")
    render(result, os.path.join(pv, "holder_wire_side_with_board.png"), 25, -20 if s > 0 else -160, crop_w,
           board=[pcb, usb, blob, wire],
           title="Wire side with board dummy, solder blobs (grey) and wires (red)")
    render(result, os.path.join(pv, "outside_usb_opening.png"), -55, -75,
           (cx - 22, cx + 22, cy - 14, cy + 22, -1, info["ledge"] + 3), board=[usb],
           title="Outside face: USB-C opening (grey = receptacle seen through the recess)")
    render(result, os.path.join(pv, "overview_inside.png"), 55, -70,
           title="Back plate, inside face: holder, JST cradle, strip clips")
    render(result, os.path.join(pv, "overview_assembled.png"), 55, -70, board=dm,
           title="With dummies: board, wires (red), JST (black), 6-LED strip")
    render(result, os.path.join(pv, "strip_clip_closeup.png"), 35, -60,
           (STRIP_CENTER[0] - 30, STRIP_CENTER[0] + 5, STRIP_CENTER[1] - 15, STRIP_CENTER[1] + 15, -1, 12),
           board=dm[4:],
           title="Strip clips hold the strip by its edges only")
    section_plot(tm, info, [pcb[0], usb[0]], os.path.join(pv, "section_usb.png"))
    print("previews in", pv)


if __name__ == "__main__":
    main()
