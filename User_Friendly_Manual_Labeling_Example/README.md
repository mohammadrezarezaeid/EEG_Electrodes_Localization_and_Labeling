# User-Friendly Manual Electrode Labeling Example

This example provides an interactive MATLAB tool for manually labeling EEG electrodes on a 3D head surface.

---

## Overview

Electrodes are manually labeled by right-clicking them on a 3D head surface and entering their numbers. A 2D map of the 256-channel EEG cap shows which electrodes have already been labeled.

The output consists of the 3D coordinates of the labeled electrodes.

---

## Files

Three files are provided:

- `run_example.m`: script to run
- `egi256_mark_electrodes.m`: labeling tool
- `result_with_surf479.mat`: example head surface

---

## How to Run

Open this folder in MATLAB and run:

```matlab
run_example
```

---

## How to Label

1. Drag with the left mouse button to rotate the head
2. Right-click an electrode (Ctrl+click on a Mac)
3. Enter the electrode number and press **OK**

The electrode is marked in red on the head and in green on the 2D map.

Keyboard shortcuts:
- `s`: save
- `u`: undo
- `d`: delete an electrode
- `h`: help

---

## 256-Channel EEG Cap

- Total electrodes to label: **258**

Breakdown:
- **256 electrodes**: standard EEG cap electrodes
- **2 electrodes**:
  - Reference (Cz): number **257**
  - Common (COM): number **258**

The 11 dummy electrodes are shown in grey on the 2D map but are not labeled.

---

## Output

The saved file contains `elec_xyz`, a 258 x 3 matrix. Each row contains the x, y, and z coordinates (in mm) of the electrode with that number.

---

## Notes

- All coordinates are defined in **SCS**, the same space as the head surface
- No MNI → SCS transformation is needed
- Electrodes that are not labeled are saved as `NaN`

---

## Visualization

![3D head surface and 2D map of the EEG cap](screenshot.png)
