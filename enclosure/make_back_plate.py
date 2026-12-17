#!/usr/bin/env python3
"""Add an ESP32-C3 Super Mini holder + USB-C opening to the Cloud lamp back plate.

The board stands upright on the inside face of the back plate. Its USB-C
receptacle points straight down into a slot that goes through the plate, so a
cable plugs in from the back of the lamp. Two grooved rails with snap hooks
hold the board; a zip-tie bridge next to it gives the LED wires strain relief.

Coordinates (same as the original part, mm):
  z = 0  outside face of the back plate (lies on the print bed)
  z = BASE_T  inside face (lamp interior); the 5 mm lip that slides into the
              cloud shell also points to +z
  y = -65.84  flat bottom edge of the cloud (the lamp stands on it)

Usage:
  python make_back_plate.py                       # uses back_plate_original.stl next to this file
  python make_back_plate.py --src-3mf Cloud_lamp_v2.3mf   # extract back plate from the Bambu 3MF
  python make_back_plate.py --no-preview          # skip PNG renders

Requires: numpy, trimesh, manifold3d, lxml (3MF input only), matplotlib (previews only).
"""

import argparse
import os
import zipfile

import numpy as np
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

# Zip-tie bridge for the LED wires (5V, GND, data)
TIE_ENABLE = True
TIE_OFFSET_Y = 12.5     # from the PCB plane toward +y (component side)
TIE_SLOT_W = 4.0        # tunnel width (fits zip ties up to ~3.6 mm)
TIE_SLOT_H = 2.0        # tunnel height
TIE_LEN = 5.0           # tunnel length (along x)
TIE_WALL = 2.0
TIE_ROOF = 1.2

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


def build(plate_tm):
    base_t = detect_base_thickness(plate_tm)
    ledge = base_t + BOSS_H                       # PCB bottom edge rests here
    mouth = ledge - USB_OVERHANG                  # receptacle mouth = top of the overmold recess
    usb_cy = PCB_T / 2 + USB_Y_GAP + USB_H / 2    # receptacle center (y, relative to PCB mid-plane)

    gx = BOARD_W / 2 + CLEAR                      # groove bottom |x|
    gy = PCB_T / 2 + PCB_T_CLEAR                  # groove half width
    wall_in = BOARD_W / 2 - GROOVE_ENGAGE         # inner edge of the groove walls |x|
    rail_out = gx + RAIL_BACK
    rail_y = gy + RAIL_WALL
    hook_z = ledge + BOARD_L + CLEAR              # underside of the snap hook
    hook_tip = BOARD_W / 2 - HOOK_ENGAGE
    top = hook_z + HOOK_T + HOOK_LEADIN

    add, cut = [], []

    # Boss under the board
    by0 = min(-rail_y, usb_cy - PLUG_H / 2) - BOSS_MARGIN
    by1 = max(rail_y, usb_cy + PLUG_H / 2) + BOSS_MARGIN
    bx = max(rail_out, PLUG_W / 2) + BOSS_MARGIN
    add.append(box(-bx, bx, by0, by1, base_t - 0.5, ledge))

    for s in (-1, 1):
        # Rail with groove (C-shape), from the boss up to the hook
        rail = box(wall_in, rail_out, -rail_y, rail_y, ledge - 0.5, hook_z)
        rail = rail - box(wall_in - 1, gx, -gy, gy, ledge, hook_z + 1)
        # Snap hook: flat underside, 45-ish lead-in ramp on top
        pts = []
        for y in (-rail_y, rail_y):
            pts += [(hook_tip, y, hook_z), (rail_out, y, hook_z),
                    (hook_tip, y, hook_z + HOOK_T), (gx + 0.2, y, top), (rail_out, y, top)]
        hook = mf.Manifold.hull_points(np.array(pts))
        part = rail + hook
        if s < 0:
            part = part.mirror([1, 0, 0])
        add.append(part)

    # USB-C: overmold recess from outside, stepped bridge, receptacle slot
    cut.append(stadium(PLUG_W, PLUG_H, 0, usb_cy, -1, mouth))
    strip = stadium(PLUG_W, PLUG_H, 0, usb_cy, mouth - 0.01, mouth + BRIDGE_LAYER) ^ \
        box(-USB_SLOT_W / 2, USB_SLOT_W / 2, -50, 50, -50, 50)
    cut.append(strip)
    cut.append(rounded_rect(USB_SLOT_W, USB_SLOT_H, USB_SLOT_R, 0, usb_cy, mouth - 0.01, ledge + 1))

    # Zip-tie bridge for the LED wires
    if TIE_ENABLE:
        ty = TIE_OFFSET_Y
        tz1 = base_t + TIE_SLOT_H + TIE_ROOF
        tie = box(-TIE_LEN / 2, TIE_LEN / 2, ty - TIE_SLOT_W / 2 - TIE_WALL, ty + TIE_SLOT_W / 2 + TIE_WALL,
                  base_t - 0.5, tz1)
        tie = tie - box(-TIE_LEN, TIE_LEN, ty - TIE_SLOT_W / 2, ty + TIE_SLOT_W / 2, base_t - 0.01, base_t + TIE_SLOT_H)
        add.append(tie)

    plate = merge_lip(plate_tm, base_t)
    holder = mf.Manifold.batch_boolean(add, mf.OpType.Add).translate([POS_X, POS_Y, 0])
    holes = mf.Manifold.batch_boolean(cut, mf.OpType.Add).translate([POS_X, POS_Y, 0])
    result = (plate + holder) - holes

    info = dict(base_t=base_t, ledge=ledge, mouth=mouth, top=top, usb_cy=usb_cy,
                boss=(-bx, bx, by0, by1), hook_z=hook_z)
    return result, info


def dummy_board(info):
    """Board model for previews only (not part of the print)."""
    l = info["ledge"]
    pcb = box(-BOARD_W / 2, BOARD_W / 2, -PCB_T / 2, PCB_T / 2, l, l + BOARD_L)
    usb = box(-USB_W / 2, USB_W / 2, PCB_T / 2 + USB_Y_GAP, PCB_T / 2 + USB_Y_GAP + USB_H,
              info["mouth"], info["mouth"] + USB_LEN)
    return pcb.translate([POS_X, POS_Y, 0]), usb.translate([POS_X, POS_Y, 0])


# ---------------------------------------------------------------------------
# Checks + previews
# ---------------------------------------------------------------------------
def check(tm, plate_tm, info):
    print(f"base (back wall) thickness: {info['base_t']:.2f} mm")
    print(f"PCB rests at z = {info['ledge']:.2f}, receptacle mouth / recess top at z = {info['mouth']:.2f}")
    print(f"holder top at z = {info['top']:.2f}")
    print(f"watertight={tm.is_watertight} winding_consistent={tm.is_winding_consistent} "
          f"is_volume={tm.is_volume} euler={tm.euler_number} bodies={len(tm.split(only_watertight=False))}")
    # Lip clearance: holder footprint vs. inner edge of the lip
    import shapely
    sec = plate_tm.section([0, 0, 1], [0, 0, info["base_t"] + 2]).to_2D(to_2D=np.eye(4))[0]
    ring = max(sec.polygons_full, key=lambda p: p.area)
    inner = shapely.Polygon(ring.interiors[0])
    x0, x1, y0, y1 = info["boss"]
    foot = shapely.box(POS_X + x0, POS_Y + min(y0, -1), POS_X + x1,
                       POS_Y + (TIE_OFFSET_Y + TIE_SLOT_W / 2 + TIE_WALL if TIE_ENABLE else y1))
    print(f"min distance holder -> lip inner edge: {inner.exterior.distance(foot):.1f} mm "
          f"(inside: {inner.contains(foot)})")
    # Through-hole check: ray along +z through the receptacle center must not hit material below the ledge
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
    check(tm, plate_tm, info)

    if a.no_preview:
        return
    pv = os.path.join(a.out, "preview")
    os.makedirs(pv, exist_ok=True)
    pcb, usb = dummy_board(info)
    cx, cy = POS_X, POS_Y
    crop = (cx - 22, cx + 22, cy - 14, cy + 22, -1, info["top"] + 2)
    board = [(pcb, (0.25, 0.6, 0.3)), (usb, (0.72, 0.72, 0.78))]
    render(result, os.path.join(pv, "inside_holder.png"), 30, -55, crop,
           title="Inside face: holder without board (view from lamp bottom side)")
    render(result, os.path.join(pv, "inside_holder_top.png"), 35, 60, crop,
           title="Inside face: holder, component side / zip-tie bridge")
    render(result, os.path.join(pv, "inside_with_board.png"), 30, -55, crop, board=board,
           title="Inside face: board dummy inserted (green = PCB, grey = USB-C)")
    render(result, os.path.join(pv, "outside_usb_opening.png"), -55, -75,
           (cx - 22, cx + 22, cy - 14, cy + 22, -1, info["ledge"] + 3), board=board[1:],
           title="Outside face: USB-C opening (grey = receptacle seen through the recess)")
    render(result, os.path.join(pv, "overview_inside.png"), 50, -70,
           title="Whole back plate, inside face")
    section_plot(tm, info, [pcb, usb], os.path.join(pv, "section_usb.png"))
    print("previews in", pv)


if __name__ == "__main__":
    main()
