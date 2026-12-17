# Cloud lamp back plate with ESP32-C3 Super Mini holder

This is a new back plate for the Cloud lamp ("Cloud_lamp_v2" 3MF).
It holds an ESP32-C3 Super Mini inside the lamp and has a USB-C opening in the back, so the lamp runs from a normal USB-C cable.
The battery box is gone.

| File | Content |
| --- | --- |
| `back_plate_esp32c3.stl` / `.3mf` | Part to print (mm, same coordinates and orientation as the original back plate) |
| `make_back_plate.py` | Parametric generator. All dimensions are variables at the top. |
| `back_plate_original.stl` | Original back plate without the battery box (object "Mihael.3mf" #2, part `Roko.3mf(1).stl`), used as the input |
| `preview/*.png` | Renders and a cross-section through the USB-C axis |

## Source geometry

- The 3MF holds 2 objects.
  `object_1.model` is the cloud shell: 227 × 132 × 40.8 mm, with a 1.2 mm wall and the name/date text on its front.
  `object_2.model` is the back plate: part 11, plus a "Generic-Cube" box and 2 negative cubes that formed the battery box.
- The back plate has a 1.5 mm flat wall (z = 0 to 1.5) in the full cloud outline.
  On top of it sits a lip 1.0 mm thick and 5 mm tall, inset 1.2 mm from the edge, which slides into the shell.
- 1.5 mm is too thin to take a USB-C plug through the side.
  The side of the plate is also covered by the shell wall once assembled.
  So the cable goes in through the flat back face.

## Design

- The board stands upright (perpendicular to the back plate), with the USB-C receptacle pointing down through the plate.
- A 2 mm boss under the board makes the wall 3.5 mm thick around the opening.
- The opening has 2 parts, both centered on the receptacle:
  - an outer recess (12.5 × 7.0 mm stadium, z 0 to 2.7) that takes the cable's overmold, so the plug seats fully;
  - an inner slot (9.5 × 3.8 mm, r 1.2, z 2.7 to 3.5) that locates the receptacle.
- Between the recess and the slot is a 0.2 mm stepped bridge layer.
  It lets the roof over the recess print without supports.
- 2 grooved rails hold the long edges of the PCB.
  The groove walls overlap the PCB faces by only 0.6 mm, which keeps the pin pads (about 1.4 mm from the edge) free for soldering.
- A snap hook on top of each rail clicks over the PCB's top edge, so plugging in the cable can't push the board out.
  The hooks have a lead-in ramp and a flat underside with a 1.1 mm overhang, which prints fine.
- A zip-tie bridge (tunnel 4 × 2 mm) 12.5 mm in front of the board gives strain relief for the 3 LED wires (5V, GND, data).
- The holder sits at x = 0, about 10 mm inside the lip at the flat bottom of the cloud, so the plate still slides into the shell.
  The top of the holder is 27.4 mm above the inside face, which leaves about 12 mm to the front panel.

### Positions (part coordinates, mm)

- USB-C axis: x = 0.0, y = -47.87.
  The receptacle mouth is at z = 2.7, and the outside face is z = 0.
- PCB mid-plane: y = -50.0.
  The PCB's bottom edge rests at z = 3.5.
- Boss: x ±12.1, y -53.35 to -43.17, z 1.5 to 3.5.
- Rail tops: z = 28.92.

### Board dimensions used (ESP32-C3 Super Mini)

| | Value | Variable |
| --- | --- | --- |
| PCB | 22.52 × 18.0 × 1.0 mm | `BOARD_L`, `BOARD_W`, `PCB_T` |
| Pin rows | 2 × 8 pins, 2.54 mm pitch, rows 15.24 mm apart | - |
| USB-C receptacle | 8.94 × 3.26 mm, on the component side | `USB_W`, `USB_H` |
| Receptacle overhang past the PCB edge | 0.8 mm (assumed) | `USB_OVERHANG` |
| Clearance | 0.3 mm per side around the outline, 0.25 mm per face in the grooves | `CLEAR`, `PCB_T_CLEAR` |

**Measure these on your board before printing:** PCB thickness, and how far the USB-C receptacle sticks out past the PCB edge.
If the receptacle overhangs less than 0.8 mm, the plug seats a little less deep.
Set `USB_OVERHANG` to the measured value and rerun the script.

## Print

- Print the plate lying flat, outside face down (z = 0 on the bed), the same way as the original.
- No supports are needed: the rails, hooks and boss are vertical or small overhangs, and the recess roof uses the stepped bridge.
- Use 0.2 mm layers, so the bridge step matches `BRIDGE_LAYER`.
  Use 3 or more walls so the rails come out solid.
- Before printing the whole plate, test-print just the holder region to check the fit.
  In the slicer, cut the plate around x ±20, y -65 to -30.

## Assembly

1. Solder 3 wires (5V, GND, data GPIO) to the pads from the component side.
   The 5V and GND pads are at the USB end.
2. Hold the board with the USB-C facing down and the components facing the zip-tie bridge (toward the top of the cloud).
   Slide it down between the rails until the hooks click over its top edge.
   The receptacle drops into the slot.
3. Run the wires over the zip-tie bridge and tie them down, then route them to the LED strip.
   Keep the strip at least 6 mm from the back edge of the shell, so the plate's 5 mm lip still slides in.
4. Push the plate into the shell and plug a USB-C cable in from the back.
   The cable leaves the lamp horizontally, so allow about 3 cm behind the lamp for the plug and the cable bend.

To remove the board, bend the two rail tops slightly outward and lift it out.

## Regenerate

```sh
python3 -m venv .venv && .venv/bin/pip install numpy trimesh manifold3d lxml matplotlib shapely rtree
.venv/bin/python make_back_plate.py                          # uses back_plate_original.stl
.venv/bin/python make_back_plate.py --src-3mf Cloud_lamp_v2.3mf   # or pull the plate out of the original 3MF
```

The script prints a manifold check, the distance from the holder to the lip, and a ray test along the USB axis.
It also redraws the PNGs in `preview/`.

Note: `back_plate_original.stl` comes from the downloaded model.
Check its license before you publish this folder.
