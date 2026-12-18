# Cloud lamp back plate: ESP32-C3 Super Mini + WS2812B strip

This is a new back plate for the Cloud lamp ("Cloud_lamp_v2" 3MF).
It replaces the battery box with a USB-powered ESP32-C3 Super Mini and an addressable LED strip.

- The board stands inside the lamp, and its USB-C port points out through the back plate.
- The 3 soldered LED wires (5V, GND, data) leave the board on one side, which the holder leaves open.
- The wires go through a zip-tie strain relief to a cradle for the JST-SM inline connector.
- A WS2812B strip lies flat in edge clips, with its LEDs facing the cloud front.
  About 38 mm of air to the front lets the light spread out and diffuse.

| File | Content |
| --- | --- |
| `back_plate_esp32c3.stl` / `.3mf` | Part to print (mm, same coordinates and orientation as the original back plate) |
| `make_back_plate.py` | Parametric generator. All dimensions are variables at the top. |
| `back_plate_original.stl` | Original back plate without the battery box (object "Mihael.3mf" #2, part `Roko.3mf(1).stl`), used as the input |
| `preview/*.png` | Renders, with dummy board, wires, connector and strip |

## Source geometry

- The cloud shell is 227 × 132 × 40.8 mm, with a 1.2 mm wall.
- The back plate has a 1.5 mm flat wall (z = 0 to 1.5).
  On top of it sits a lip 1.0 mm thick and 5 mm tall, inset 1.2 mm from the edge, which slides into the shell.
- 1.5 mm is too thin for a side USB-C opening, and the shell wall covers the side once assembled.
  So the cable goes in through the flat back face.

## ESP32 holder

The holder is at x = 0, y = -50 (PCB mid-plane), above the flat bottom of the cloud.
Its component side faces up toward the cloud top (+y).

- **USB-C seat.**
  - A 2 mm boss under the board makes the wall 3.5 mm thick there.
  - The outer recess is a 12.5 × 7.0 mm stadium, z 0 to 2.7, centered at x 0, y -47.87, and takes the cable's overmold.
  - A 0.2 mm stepped bridge layer sits above the recess.
  - The inner slot is 9.5 × 3.8 mm, z 2.7 to 3.5, and locates the receptacle.
  - The PCB's bottom edge rests at z 3.5, and the receptacle mouth is at z 2.7.
- **Side without wires.**
  - A full grooved rail holds this edge, overlapping each face by 0.6 mm.
  - A snap hook on top holds the PCB's top edge.
- **Wire side.**
  - Nothing touches this edge for 0 to 14.5 mm above the PCB's USB end (`WIRE_GAP_START`, `WIRE_GAP_END`).
  - The board is held there by a post standing outside the PCB edge and behind the PCB back face.
    The wires leave on the component side, in front of the post.
    Blobs on the back side stay inside the PCB edge.
  - A short grooved top segment and a snap hook hold the top corner.
    The underside of the segment rises at 45°, so it prints without supports.
  - At the bottom, the receptacle in its slot and the boss hold the board.
- **Retention.**
  - Pushing a plug in presses the board up against the 2 snap hooks.
  - Pulling a plug out presses it down onto the boss.
- **Strain relief.**
  - A zip-tie bridge stands on the wire side, about 13 mm beyond the PCB edge (22 mm from the board center).
    The tie goes through the tunnel and around the 3 wires, so pulling on a wire doesn't load the solder joints.
- **JST cradle** (center x 40, y -42, along x).
  - It is a U-channel for a 10 × 7 × 30 mm mated connector.
  - The floor is raised 3.2 mm, with a zip-tie tunnel under it to strap the connector down.

## LED strip clips

- `STRIP_MODE = "flat"` (the default) holds the strip flat on the plate.
  - Each clip is a pair of posts, 6 mm long, with lips that reach 0.7 mm over each strip edge.
  - The gap is 10.6 mm wide (strip 10 + 2 × 0.3), with 3.5 mm under the lips.
  - The lips have a lead-in chamfer on top, so the strip can be pushed in from above or slid in from the end.
  - The LEDs are never covered.
- **Main run:** the measured 190 mm strip runs along y = -22 (the widest part of the cloud), centered at x = -5, with 8 clips from x = -99.5 to 89.5. Its input end points toward the wire side.
  Its input end, with the end cap and leads, points to the wire side (+x), toward the JST cradle.
- **Extra clips** for a longer strip later, at 27 mm spacing:
  - Rows y = -27 and y = +27, plus x = -67.5 on the main row.
  - You can run a longer strip as parallel rows, with folded corners or short wire jumpers between them.
  - The script places a clip only where it is at least 5 mm from the lip and 3 mm from the holder, wires, JST cradle and strip end cap.
  - Edit `CLIP_ROWS_Y` and `CLIP_PITCH` to change the grid.
- A flat strip cannot bend sideways in its own plane, so the runs are straight rather than curved.
- `STRIP_MODE = "edge"` (optional) stands the strip on its edge in 3.6 mm slots, with the LEDs facing sideways.
  This gives more indirect light.

## Parameters to tweak (top of `make_back_plate.py`)

| Variable | Default | Meaning |
| --- | --- | --- |
| `WIRE_SIDE` | `"left"` | Edge the wires are soldered to, seen from the component side with the USB-C pointing down |
| `WIRE_GAP_START`, `WIRE_GAP_END` | 0, 14.5 | Open part of the wire-side edge, in mm from the PCB's USB end (pins at about 1.7 + n × 2.54) |
| `BLOB_H`, `WIRE_POST_FACE` | 3.0 (measured), 0 | Blob height; how far the wire-side post sits behind the PCB back face |
| `USB_OVERHANG` | 0.8 | How far the receptacle sticks out past the PCB edge |
| `PCB_T`, `CLEAR`, `PCB_T_CLEAR` | 1.0, 0.3, 0.25 | Board thickness and clearances |
| `STRIP_W`, `STRIP_CLR`, `STRIP_H` | 10, 0.3, 3.5 | Strip width, clearance per side, height under the lips |
| `STRIP_MODE` | `"flat"` | `"flat"` or `"edge"` |
| `STRIP_CENTER`, `STRIP_LEN`, `STRIP_INPUT_END` | (-5, -22), 190 (measured), wire side | Main run position |
| `CLIP_PITCH`, `CLIP_ROWS_Y` | 27, [-27, 0, 27, 50] | Clip grid (rows that fit only one clip are dropped) |
| `JST_POS`, `JST_ALONG_Y`, `JST_W/H/L` | (40, -42), False, 10/7/30 | Connector cradle |
| `POS_X`, `POS_Y` | 0, -50 | Board position |

## Measure before printing

- **Wire positions.** Find where on the edge the wires leave the board.
  In the photo they come off the left edge, about 1.5 to 11 mm from the USB end (pins 1, 2 and 4), so the gap is 0 to 14.5 mm.
  If yours are further up, raise `WIRE_GAP_END`.
  Keep at least about 4 mm of edge at the top for the top segment.
- **Wire exit.** Check that the wires leave on the component side.
  If they leave behind the board, increase `WIRE_POST_FACE`.
- **Blob height.** Measure it on both faces.
  The wire-side zone has nothing near either face.
  The rail on the other side touches only the outer 0.6 mm of the PCB.
- **USB-C overhang.** Measure how far the receptacle sticks out past the PCB edge, and the PCB thickness.
- **Strip.** Measure its width and its height including the LEDs.
  For a bare strip without silicone, about 2.5 mm under the lips gives a snugger fit (`STRIP_H`).
- **JST connector.** Measure its width and height when mated.

## Print

- Print the plate lying flat, outside face down (z = 0 on the bed), the same way as the original.
- No supports are needed.
- Use 0.2 mm layers (to match `BRIDGE_LAYER`) and 3 or more walls.
- First test-print the holder area only: in the slicer, cut x -20 to +30, y -65 to -40.

## Assembly

1. Hold the board with the USB-C facing down and the components facing the cloud top.
   Lower it between the rails, with the wire side toward the zip-tie bridge and JST cradle.
   Push until both hooks click over the top edge.
2. Bend the wires down in front of the wire-side post, then lay them over the zip-tie bridge and tie them down.
   Leave a small loop between the board and the tie.
3. Lay the JST connector in the cradle and strap it down with a zip tie through the tunnel.
4. Press the strip into the 4 main clips, with its input end on the JST side.
5. Keep the extra wire length coiled flat on the plate, away from the lip.
   Push the plate into the shell and plug in a USB-C cable from the back.
   Allow about 3 cm behind the lamp for the plug.

## Generate the STL

The base model is "Cloud lamp v2" by Filip Sabljić on MakerWorld.
It is published under MakerWorld's Standard Digital File License, which does not allow redistributing its files.
This repo therefore ships only the generator script and preview renders, not the meshes.
Download the 3MF from MakerWorld yourself, then run:

```sh
uv run --no-project --python 3.12 \
  --with numpy --with scipy --with networkx --with trimesh --with manifold3d \
  --with shapely --with rtree --with lxml --with matplotlib \
  python make_back_plate.py --src-3mf Cloud_lamp_v2.3mf
```

This writes `back_plate_esp32c3.stl`, `back_plate_esp32c3.3mf` and `back_plate_original.stl` next to the script (all git-ignored).
Later runs can drop `--src-3mf` and reuse `back_plate_original.stl`.

The script prints a manifold check, where the clips went, and a ray test along the USB axis.
It also redraws `preview/`.
