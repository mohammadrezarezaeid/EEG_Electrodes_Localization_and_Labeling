% User-friendly manual labeling example
% Press Run. A 3D head and a 2D map of the EEG cap will open.
% Right-click an electrode on the head and type its number.

load('result_with_surf479.mat')

egi256_mark_electrodes(sHeadwith.Vertices, sHeadwith.Faces)