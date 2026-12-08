function [elecXYZ, elecVtx] = egi256_mark_electrodes(V, F, varargin)
%EGI256_MARK_ELECTRODES  Mark EGI HydroCel GSN-256 electrodes on a 3-D head mesh.
%
%   egi256_mark_electrodes(V, F)                 V: N-by-3 vertices, F: M-by-3 faces
%   egi256_mark_electrodes(S)                    S: mesh struct (Vertices/Faces from
%                                                Brainstorm, pos/tri from FieldTrip, ...)
%   egi256_mark_electrodes('tess_head.mat')      .mat file that holds such a struct
%   [XYZ, VTX] = egi256_mark_electrodes(...)     waits until the window is closed and
%                                                returns the 258-by-3 matrix and the
%                                                vertex index of every electrode
%   egi256_mark_electrodes()                     demo on a synthetic head
%
%   Options (name/value):
%     'Init'    258-by-3 matrix from an earlier session (NaN rows = not marked), or a
%               .mat file saved by this tool -> resume where you stopped
%               (an Init in m or cm, e.g. an older save, is converted to mm)
%     'VarName' name of the live copy in the base workspace (default 'elec_xyz';
%               the vertex indices go to '<VarName>_vertex'). '' = no live copy.
%     'UpAxis'  direction of the top of the head in mesh coordinates (default [0 0 1])
%
%   Matrix convention: row n = electrode n, columns = x, y, z of the marked vertex
%   in mm (a mesh stored in m or cm, e.g. a Brainstorm surface, is converted to mm).
%   Rows 1-256 = E1-E256, row 257 = Cz (VREF), row 258 = COM. Unmarked rows are NaN.
%
%   3-D window (mouse)
%     left-drag ................ rotate
%     right-click .............. mark the vertex under the cursor
%                                (macOS: Ctrl+click or two-finger click)
%     Shift+drag / middle-drag . pan
%     scroll wheel, + / - ...... zoom
%   Keys (both windows)
%     u or Ctrl+Z  undo          d  delete an electrode     s  save to .mat
%     r  reset view              e  show/hide mesh edges    l  show/hide 3-D labels
%     h  help
%   2-D window: click a circle to choose the number proposed in the next prompt.
%   The 11 dummy electrodes are drawn as grey dashed circles, for orientation only
%   (they cannot be marked and have no row in the matrix).
%
%   Marking an electrode: right-click the head -> the picked vertex turns yellow and
%   a dialog asks for the electrode number (e.g. 33; "Cz" and "COM" also accepted).
%   Row 33 of the matrix then gets the vertex coordinates, a red dot with the
%   label "33" appears on the vertex, and circle 33 of the 2-D map turns green.
%   Marking a number again moves it (after confirmation).

% =====================================================================
% Inputs
% =====================================================================
args = varargin;
if nargin == 0
    [V, F] = demoHead();
else
    if ischar(V) || isa(V, 'string')            % .mat file that holds a mesh struct
        V = load(char(V));
    end
    if isstruct(V)
        if nargin >= 2, args = [{F}, args]; end
        [V, F] = meshFromStruct(V);
    elseif nargin < 2
        error('egi256_mark_electrodes:input', ...
            'Give vertices and faces, a mesh struct, or a .mat file with a mesh struct.');
    end
end

opt = struct('Init', [], 'VarName', 'elec_xyz', 'UpAxis', [0 0 1]);
if mod(numel(args), 2) ~= 0
    error('egi256_mark_electrodes:input', 'Options must come in name/value pairs.');
end
for ia = 1:2:numel(args)
    switch lower(char(args{ia}))
        case 'init',    opt.Init    = args{ia+1};
        case 'varname', opt.VarName = char(args{ia+1});
        case 'upaxis',  opt.UpAxis  = double(args{ia+1});
        otherwise
            error('egi256_mark_electrodes:input', 'Unknown option "%s".', char(args{ia}));
    end
end

V = double(V);
F = double(F);
if size(V, 2) ~= 3 && size(V, 1) == 3, V = V.'; end
if size(F, 2) ~= 3 && size(F, 1) == 3, F = F.'; end
if size(V, 2) ~= 3 || size(F, 2) ~= 3
    error('egi256_mark_electrodes:input', 'V must be N-by-3 and F must be M-by-3 (triangles).');
end
if min(F(:)) == 0
    F = F + 1;
    warning('egi256_mark_electrodes:zeroBased', 'Faces look 0-based; added 1 to every index.');
end
if any(F(:) < 1) || any(F(:) > size(V, 1)) || any(F(:) ~= round(F(:)))
    error('egi256_mark_electrodes:input', 'Face indices must be integers in 1..size(V,1).');
end

% Work in millimetres. A head is ~0.2-0.4 m across, so the mesh size tells the
% unit (Brainstorm, for example, stores its surfaces in metres).
headSize = norm(max(V, [], 1) - min(V, [], 1));
if headSize < 2
    unitScale = 1000;          % metres -> mm
elseif headSize < 100
    unitScale = 10;            % centimetres -> mm
else
    unitScale = 1;             % already mm
end
if unitScale ~= 1
    V = V * unitScale;
    fprintf('egi256_mark_electrodes: mesh converted to mm (x%d).\n', unitScale);
end

% =====================================================================
% Constants and state (shared with the nested callbacks below)
% =====================================================================
NE    = 258;                                          % 256 + Cz + COM
names = [arrayfun(@(k) sprintf('E%d', k), 1:256, 'UniformOutput', false), {'Cz', 'COM'}];
tags  = [arrayfun(@(k) sprintf('%d',  k), 1:256, 'UniformOutput', false), {'Cz', 'COM'}];
GREEN = [0.30 0.80 0.35];
WHITE = [1 1 1];

XYZ       = nan(NE, 3);        % THE electrode matrix: row n = electrode n
VTX       = nan(NE, 1);        % vertex index of electrode n
hDot      = gobjects(NE, 1);   % red dots (3-D)
hTag      = gobjects(NE, 1);   % number labels (3-D)
tagVis    = false(NE, 1);      % current visibility of the 3-D labels
undoStack = zeros(0, 2);       % rows: [electrode, previous vertex (NaN = was unmarked)]
lastN     = 0;                 % last electrode marked
pick      = [];                % number chosen by clicking the 2-D map
dirty     = false;             % unsaved changes?
busy      = false;             % a marking dialog is open
showTags  = true;
dragMode  = '';
lastPt    = [0 0];
statusMsg = 'Right-click on the head to mark an electrode.';
saveFile  = fullfile(pwd, 'egi256_electrodes.mat');

% mesh geometry used for picking and for placing the markers
bbMin  = min(V, [], 1);
bbMax  = max(V, [], 1);
bbDiag = norm(bbMax - bbMin);
pickR  = 1.01 * maxEdgeLength(V, F);  % any triangle hit by a ray has a corner this close to it
detTol = 1e-12 * bbDiag^2;
VN     = vertexNormals(V, F);
dotOff = 0.004 * bbDiag;       % dots and labels sit slightly outside the skin so
tagOff = 0.010 * bbDiag;       % the surface does not swallow them
up     = opt.UpAxis(:).' / norm(opt.UpAxis);

helpText = { ...
    'Left-drag: rotate  |  Right-click (Ctrl+click on Mac): mark  |  Shift-drag: pan  |  Scroll or +/-: zoom', ...
    'u: undo    d: delete    s: save    r: reset view    e: mesh edges    l: labels    h: help'};

scr = get(0, 'ScreenSize');
W1  = max(500, round(0.5 * scr(3)) - 40);
H1  = max(450, scr(4) - 160);

% =====================================================================
% 3-D window
% =====================================================================
fig3 = figure('Name', 'EGI-256 electrode marking - 3-D head', 'NumberTitle', 'off', ...
    'Color', 'w', 'MenuBar', 'none', 'ToolBar', 'none', 'Units', 'pixels', ...
    'Position', [20, 70, W1, H1]);
ax = axes('Parent', fig3, 'Units', 'normalized', 'Position', [0.01 0.08 0.98 0.84]);
hMesh = patch('Parent', ax, 'Vertices', V, 'Faces', F, ...
    'FaceColor', [0.92 0.77 0.66], 'EdgeColor', 'none', 'FaceLighting', 'gouraud', ...
    'AmbientStrength', 0.35, 'DiffuseStrength', 0.75, 'SpecularStrength', 0.10);
pad = 0.05 * bbDiag;
set(ax, 'XLim', [bbMin(1) - pad, bbMax(1) + pad], ...
        'YLim', [bbMin(2) - pad, bbMax(2) + pad], ...
        'ZLim', [bbMin(3) - pad, bbMax(3) + pad]);
view(ax, 3);
axis(ax, 'equal');
axis(ax, 'vis3d');
axis(ax, 'off');
set(ax, 'CameraUpVector', up);
set(fig3, 'CurrentAxes', ax);
hLight = camlight('headlight');
drawnow;
camProps = {'CameraPosition', 'CameraTarget', 'CameraUpVector', 'CameraViewAngle'};
cam0 = get(ax, camProps);
cam0{4} = 2 * atand(0.52 * bbDiag / norm(cam0{1} - cam0{2}));  % head's bounding sphere fills the view
set(ax, camProps, cam0);                 % freeze the camera (manual mode)

hStat = uicontrol('Parent', fig3, 'Style', 'text', 'Units', 'normalized', ...
    'Position', [0.01 0.925 0.98 0.065], 'BackgroundColor', 'w', 'FontSize', 11, ...
    'HorizontalAlignment', 'center', 'String', '');
uicontrol('Parent', fig3, 'Style', 'text', 'Units', 'normalized', ...
    'Position', [0.01 0.005 0.98 0.06], 'BackgroundColor', 'w', ...
    'ForegroundColor', [0.35 0.35 0.35], 'FontSize', 9, ...
    'HorizontalAlignment', 'center', 'String', helpText);

try, disableDefaultInteractivity(ax); catch, end              % R2018b+: no built-in drag/zoom
try, set(get(ax, 'Toolbar'), 'Visible', 'off'); catch, end    % R2018b+: hide the axes toolbar
set(fig3, 'WindowButtonDownFcn', @onDown3, 'WindowButtonUpFcn', @onUp3, ...
    'WindowScrollWheelFcn', @onScroll3, 'WindowKeyPressFcn', @onKey, ...
    'CloseRequestFcn', @onClose);

% =====================================================================
% 2-D window (EGI 2-D sensor map)
% =====================================================================
P2 = egi256Layout2D();                       % 258-by-2, Cz at (0,0), nose towards +y
R2 = 0.027;                                  % circle radius in layout units
th = linspace(0, 2*pi, 37).';
th(end) = [];
nT = numel(th);
CX = bsxfun(@plus, R2 * cos(th), P2(:, 1).');    % nT-by-NE circle outlines
CY = bsxfun(@plus, R2 * sin(th), P2(:, 2).');

fig2 = figure('Name', 'EGI HydroCel GSN-256 - 2-D map', 'NumberTitle', 'off', ...
    'Color', 'w', 'MenuBar', 'none', 'ToolBar', 'none', 'Units', 'pixels', ...
    'Position', [W1 + 30, 70, max(450, scr(3) - W1 - 50), H1]);
ax2 = axes('Parent', fig2, 'Units', 'normalized', 'Position', [0.01 0.07 0.98 0.86]);
hCirc = patch('Parent', ax2, 'Vertices', [CX(:), CY(:)], ...
    'Faces', reshape(1:nT*NE, nT, NE).', 'FaceColor', 'flat', ...
    'FaceVertexCData', repmat(WHITE, NE, 1), 'EdgeColor', [0.25 0.25 0.25], 'LineWidth', 0.8);
PD = egi256Dummies2D();                      % 11 dummy electrodes: shown only, no row in the matrix
DX = bsxfun(@plus, R2 * cos(th), PD(:, 1).');
DY = bsxfun(@plus, R2 * sin(th), PD(:, 2).');
patch('Parent', ax2, 'Vertices', [DX(:), DY(:)], ...
    'Faces', reshape(1:nT*size(PD, 1), nT, size(PD, 1)).', 'FaceColor', [0.85 0.85 0.85], ...
    'EdgeColor', [0.45 0.45 0.45], 'LineStyle', '--', 'LineWidth', 0.8, 'HitTest', 'off');
hNext = line('Parent', ax2, 'XData', NaN, 'YData', NaN, 'Color', [0 0.45 1], ...
    'LineWidth', 2, 'HitTest', 'off');
hLab2 = gobjects(NE, 1);
for ie = 1:NE
    hLab2(ie) = text(P2(ie, 1), P2(ie, 2), tags{ie}, 'Parent', ax2, ...
        'HorizontalAlignment', 'center', 'VerticalAlignment', 'middle', ...
        'FontUnits', 'pixels', 'FontSize', 9, 'HitTest', 'off');
end
axis(ax2, 'equal');
axis(ax2, 'off');
mrg = 0.05;
Pall = [P2; PD];
set(ax2, 'XLim', [min(Pall(:, 1)) - mrg, max(Pall(:, 1)) + mrg], ...
         'YLim', [min(Pall(:, 2)) - mrg, max(Pall(:, 2)) + mrg]);
hTitle2 = title(ax2, '', 'FontSize', 12);
uicontrol('Parent', fig2, 'Style', 'text', 'Units', 'normalized', ...
    'Position', [0.01 0.005 0.98 0.06], 'BackgroundColor', 'w', ...
    'ForegroundColor', [0.35 0.35 0.35], 'FontSize', 9, 'HorizontalAlignment', 'center', ...
    'String', {'white = not marked     green = marked     grey dashed = dummy electrode (display only)', ...
               'blue ring = number proposed in the next prompt (click a circle to change it)'});

try, disableDefaultInteractivity(ax2); catch, end
try, set(get(ax2, 'Toolbar'), 'Visible', 'off'); catch, end
set(fig2, 'WindowButtonDownFcn', @onDown2, 'WindowKeyPressFcn', @onKey, ...
    'CloseRequestFcn', @onClose);
try
    set(fig2, 'SizeChangedFcn', @fitLabels2);
catch
    set(fig2, 'ResizeFcn', @fitLabels2);
end

% =====================================================================
% Start
% =====================================================================
if ~isempty(opt.Init), loadInit(opt.Init); end
fitLabels2();
updateStatus();
pushToBase();
figure(fig3);

if nargout > 0                 % block until the window is closed
    uiwait(fig3);
    elecXYZ = XYZ;
    elecVtx = VTX;
end

% =====================================================================
% Nested callbacks (they share the variables above)
% =====================================================================

    % ------------------------------------------------------- 3-D mouse
    function onDown3(~, ~)
        if busy, return; end
        switch get(fig3, 'SelectionType')
            case 'normal'                   % left button: rotate
                beginDrag('rotate');
            case 'extend'                   % Shift+left or middle button: pan
                beginDrag('pan');
            case 'alt'                      % right button or Ctrl+left: mark
                markUnderCursor();
        end
    end

    function beginDrag(mode)
        dragMode = mode;
        lastPt = get(fig3, 'CurrentPoint');
        set(fig3, 'WindowButtonMotionFcn', @onMove3);
    end

    function onMove3(~, ~)
        if isempty(dragMode), return; end
        pt = get(fig3, 'CurrentPoint');
        d = pt - lastPt;
        lastPt = pt;
        if strcmp(dragMode, 'rotate')
            orbitCamera(d(1), d(2));
        else
            panCamera(d(1), d(2));
        end
    end

    function onUp3(~, ~)
        dragMode = '';
        set(fig3, 'WindowButtonMotionFcn', '');
    end

    function onScroll3(~, evt)
        camzoom(ax, 1.15 ^ (-evt.VerticalScrollCount));
    end

    % ---------------------------------------------------------- camera
    function orbitCamera(dx, dy)
        % Turntable rotation about the head axis 'up' (like rotate3d):
        % horizontal drag turns the head about 'up', vertical drag tilts it.
        rate = 0.4;                                      % degrees per pixel
        T = get(ax, 'CameraTarget');
        w = get(ax, 'CameraPosition') - T;               % target -> camera
        w = rotateVector(w, up, -rate * dx);
        r = cross(-w, up);                               % screen-right direction
        if norm(r) < 1e-9 * norm(w)                      % exactly at a pole
            [~, im] = min(abs(w));
            e = zeros(1, 3);
            e(im) = 1;
            r = cross(-w, e);
        end
        a0 = acosd(max(-1, min(1, dot(w, up) / norm(w)))); % polar angle of the camera
        a1 = min(max(a0 + rate * dy, 2), 178);           % keep off the poles
        w  = rotateVector(w, r / norm(r), a1 - a0);
        set(ax, 'CameraPosition', T + w, 'CameraUpVector', up);
        cameraChanged();
    end

    function panCamera(dx, dy)
        T = get(ax, 'CameraTarget');
        P = get(ax, 'CameraPosition');
        v = T - P;
        dist = norm(v);
        v = v / dist;
        r = cross(v, get(ax, 'CameraUpVector'));
        r = r / norm(r);
        u = cross(r, v);
        pp = getpixelposition(ax);
        s  = 2 * dist * tand(get(ax, 'CameraViewAngle') / 2) / min(pp(3:4)); % data units per pixel
        sh = -(dx * r + dy * u) * s;
        set(ax, 'CameraTarget', T + sh, 'CameraPosition', P + sh);
        cameraChanged();
    end

    function resetView()
        set(ax, camProps, cam0);
        cameraChanged();
    end

    function cameraChanged()
        camlight(hLight, 'headlight');                   % light follows the camera
        updateTagVisibility();
    end

    function updateTagVisibility()
        % hide labels of electrodes on the far side of the head
        want = false(NE, 1);
        m = find(~isnan(VTX));
        if ~isempty(m)
            vd = get(ax, 'CameraPosition') - get(ax, 'CameraTarget');
            want(m) = showTags & (VN(VTX(m), :) * (vd(:) / norm(vd)) > -0.15);
        end
        on  = find(want & ~tagVis);
        off = find(~want & tagVis);
        if ~isempty(on),  set(hTag(on),  'Visible', 'on');  end
        if ~isempty(off), set(hTag(off), 'Visible', 'off'); end
        tagVis = want;
    end

    % --------------------------------------------------------- picking
    function vi = pickVertex()
        % Vertex under the mouse: intersect the line of sight through the cursor
        % with the mesh (Moller-Trumbore), keep the hit nearest to the camera,
        % then take the corner of the hit triangle closest to the hit point.
        vi = [];
        cp = get(ax, 'CurrentPoint');                    % 2 points on the line of sight
        p0 = cp(1, :);
        p1 = cp(2, :);
        cam = get(ax, 'CameraPosition');
        if sum((p1 - cam).^2) < sum((p0 - cam).^2)       % make p0 the camera side
            tmp = p0; p0 = p1; p1 = tmp;
        end
        d = p1 - p0;
        if ~any(d), return; end
        d = d / norm(d);
        % candidate triangles: those with a corner within pickR of the line
        Wv = bsxfun(@minus, V, p0);
        tp = Wv * d.';
        near = (sum(Wv.^2, 2) - tp.^2) <= pickR^2;
        fc = find(any(reshape(near(F), size(F)), 2));
        if isempty(fc), return; end
        v0 = V(F(fc, 1), :);
        e1 = V(F(fc, 2), :) - v0;
        e2 = V(F(fc, 3), :) - v0;
        D  = repmat(d, numel(fc), 1);
        pv = cross(D, e2, 2);
        dt = sum(e1 .* pv, 2);
        tv = bsxfun(@minus, p0, v0);
        qv = cross(tv, e1, 2);
        bu = sum(tv .* pv, 2) ./ dt;                     % barycentric u
        bv = sum(D  .* qv, 2) ./ dt;                     % barycentric v
        tt = sum(e2 .* qv, 2) ./ dt;                     % distance along the line
        hit = abs(dt) > detTol & bu >= -1e-9 & bv >= -1e-9 & bu + bv <= 1 + 1e-9 & tt >= 0;
        if ~any(hit), return; end
        tt(~hit) = Inf;
        [tHit, kh] = min(tt);
        q   = p0 + tHit * d;
        tri = F(fc(kh), :);
        [~, j] = min(sum(bsxfun(@minus, V(tri, :), q).^2, 2));
        vi = tri(j);
    end

    % --------------------------------------------------------- marking
    function markUnderCursor()
        vi = pickVertex();
        if isempty(vi)
            updateStatus('No head surface under the cursor.');
            return;
        end
        busy = true;
        pv = V(vi, :) + dotOff * VN(vi, :);
        hTmp = line('Parent', ax, 'XData', pv(1), 'YData', pv(2), 'ZData', pv(3), ...
            'LineStyle', 'none', 'Marker', 'o', 'MarkerSize', 11, ...
            'MarkerFaceColor', [1 0.85 0], 'MarkerEdgeColor', 'k', ...
            'Clipping', 'off', 'HitTest', 'off');
        drawnow;
        try
            n = askElectrode(vi);
        catch err
            if isgraphics(hTmp), delete(hTmp); end
            busy = false;
            rethrow(err);
        end
        if isgraphics(hTmp), delete(hTmp); end
        busy = false;
        if isempty(n) || ~isgraphics(fig3), return; end
        undoStack(end + 1, :) = [n, VTX(n)];
        setElectrode(n, vi);
        lastN = n;
        pick  = [];
        updateStatus(sprintf('%s  ->  vertex %d   (x, y, z) = (%.2f, %.2f, %.2f) mm', ...
            names{n}, vi, V(vi, :)));
    end

    function n = askElectrode(vi)
        n = [];
        nx = suggestedNext();
        if isempty(nx), defStr = ''; else, defStr = sprintf('%d', nx); end
        prompt = sprintf(['Vertex %d    (x, y, z) = (%.2f, %.2f, %.2f) mm\n\n' ...
                          'Electrode number  (1-256,  257 = Cz,  258 = COM):'], vi, V(vi, :));
        while true
            a = inputdlg(prompt, 'Mark electrode', [1 50], {defStr});
            if isempty(a), return; end                   % Cancel
            n = parseElectrode(a{1});
            if ~isempty(n), break; end
            uiwait(errordlg(sprintf(['"%s" is not a valid electrode.\n' ...
                'Use 1-256, 257 (or Cz) or 258 (or COM).'], strtrim(a{1})), ...
                'Invalid number', 'modal'));
            defStr = a{1};
        end
        if ~isnan(VTX(n))
            if VTX(n) == vi
                updateStatus(sprintf('%s is already marked on this vertex.', names{n}));
                n = [];
                return;
            end
            q = questdlg(sprintf('%s is already marked (vertex %d).\nMove it to vertex %d?', ...
                names{n}, VTX(n), vi), 'Already marked', 'Move', 'Cancel', 'Move');
            if ~strcmp(q, 'Move'), n = []; return; end
        end
        other = find(VTX == vi);
        other(other == n) = [];
        if ~isempty(other)
            q = questdlg(sprintf('Vertex %d already holds %s.\nMark %s on the same vertex anyway?', ...
                vi, names{other(1)}, names{n}), 'Vertex already used', 'Yes', 'Cancel', 'Cancel');
            if ~strcmp(q, 'Yes'), n = []; end
        end
    end

    function setElectrode(n, vi)
        % Put electrode n on vertex vi (vi = NaN removes it): matrix row,
        % red dot + label in 3-D, circle colour in 2-D.
        if isgraphics(hDot(n)), delete(hDot(n)); end
        if isgraphics(hTag(n)), delete(hTag(n)); end
        tagVis(n) = false;
        VTX(n) = vi;
        c = get(hCirc, 'FaceVertexCData');
        if isnan(vi)
            XYZ(n, :) = NaN;
            c(n, :) = WHITE;
        else
            XYZ(n, :) = V(vi, :);
            pd = V(vi, :) + dotOff * VN(vi, :);
            pt = V(vi, :) + tagOff * VN(vi, :);
            hDot(n) = line('Parent', ax, 'XData', pd(1), 'YData', pd(2), 'ZData', pd(3), ...
                'LineStyle', 'none', 'Marker', 'o', 'MarkerSize', 8, ...
                'MarkerFaceColor', [0.95 0 0], 'MarkerEdgeColor', [0.45 0 0], ...
                'Clipping', 'off', 'HitTest', 'off');
            hTag(n) = text(pt(1), pt(2), pt(3), tags{n}, 'Parent', ax, ...
                'HorizontalAlignment', 'center', 'VerticalAlignment', 'bottom', ...
                'Margin', 5, 'FontSize', 10, 'FontWeight', 'bold', 'Color', 'k', ...
                'Clipping', 'off', 'HitTest', 'off', 'Visible', 'off');
            c(n, :) = GREEN;
        end
        set(hCirc, 'FaceVertexCData', c);
        dirty = true;
        updateTagVisibility();
        pushToBase();
    end

    function nx = suggestedNext()
        if ~isempty(pick), nx = pick; return; end
        order = [lastN + 1:NE, 1:lastN];
        nx = order(find(isnan(VTX(order)), 1));
    end

    function undoLast()
        if isempty(undoStack)
            updateStatus('Nothing to undo.');
            return;
        end
        n  = undoStack(end, 1);
        vi = undoStack(end, 2);
        undoStack(end, :) = [];
        setElectrode(n, vi);
        if isnan(vi)
            updateStatus(sprintf('Undo: %s removed.', names{n}));
        else
            updateStatus(sprintf('Undo: %s back on vertex %d.', names{n}, vi));
        end
    end

    function deleteElectrode()
        def = '';
        if lastN > 0 && ~isnan(VTX(lastN)), def = sprintf('%d', lastN); end
        a = inputdlg('Electrode to delete (1-256, 257 = Cz, 258 = COM):', ...
            'Delete electrode', [1 50], {def});
        if isempty(a), return; end
        n = parseElectrode(a{1});
        if isempty(n) || isnan(VTX(n))
            updateStatus(sprintf('"%s" is not a marked electrode.', strtrim(a{1})));
            return;
        end
        undoStack(end + 1, :) = [n, VTX(n)];
        setElectrode(n, NaN);
        updateStatus(sprintf('%s deleted.', names{n}));
    end

    % ---------------------------------------------------------- 2-D map
    function onDown2(~, ~)
        cp = get(ax2, 'CurrentPoint');
        [d2, n] = min(sum(bsxfun(@minus, P2, cp(1, 1:2)).^2, 2));
        if sqrt(d2) <= 1.4 * R2
            pick = n;
            updateStatus(sprintf('%s chosen on the 2-D map: right-click its position on the head.', names{n}));
        else
            pick = [];
            updateStatus();
        end
    end

    function fitLabels2(~, ~)
        % scale the 2-D labels with the window so they stay inside their circles
        if ~isgraphics(ax2), return; end
        pp = getpixelposition(ax2);
        s  = min(pp(3) / diff(get(ax2, 'XLim')), pp(4) / diff(get(ax2, 'YLim')));
        fs = max(5, 1.0 * R2 * s);
        set(hLab2(1:257), 'FontSize', fs);
        set(hLab2(258),   'FontSize', 0.8 * fs);         % 'COM' is wider
    end

    % ------------------------------------------------------------ keys
    function onKey(~, evt)
        if busy, return; end
        switch lower(evt.Key)
            case 'u', undoLast();
            case 'z'
                if any(ismember({'control', 'command'}, evt.Modifier)), undoLast(); end
            case 'd', deleteElectrode();
            case 's', saveToFile();
            case 'r', resetView();
            case 'e', toggleEdges();
            case 'l', showTags = ~showTags; updateTagVisibility();
            case 'h', helpdlg(helpText, 'EGI-256 marking - controls');
            case {'add', 'equal'},       camzoom(ax, 1.25);
            case {'subtract', 'hyphen'}, camzoom(ax, 0.8);
        end
    end

    function toggleEdges()
        if ischar(get(hMesh, 'EdgeColor'))               % currently 'none'
            set(hMesh, 'EdgeColor', [0.45 0.33 0.28]);
        else
            set(hMesh, 'EdgeColor', 'none');
        end
    end

    % ------------------------------------------------------- status/IO
    function updateStatus(msg)
        if nargin > 0, statusMsg = msg; end
        if ~isgraphics(fig3) || ~isgraphics(fig2), return; end
        nM = sum(~isnan(VTX));
        nx = suggestedNext();
        if isempty(nx)
            nxs = 'all electrodes marked';
            set(hNext, 'XData', NaN, 'YData', NaN);
        else
            nxs = sprintf('next proposed: %s', names{nx});
            set(hNext, 'XData', P2(nx, 1) + 1.35 * R2 * cos([th; th(1)]), ...
                       'YData', P2(nx, 2) + 1.35 * R2 * sin([th; th(1)]));
        end
        set(hStat, 'String', {sprintf('Marked %d / %d   (%s)', nM, NE, nxs), statusMsg});
        set(hTitle2, 'String', sprintf('EGI HydroCel GSN-256   -   marked %d / %d', nM, NE));
    end

    function pushToBase()
        if isempty(opt.VarName), return; end
        assignin('base', opt.VarName, XYZ);
        assignin('base', [opt.VarName '_vertex'], VTX);
    end

    function ok = saveToFile()
        ok = false;
        [f, p] = uiputfile('*.mat', 'Save electrode positions', saveFile);
        if isequal(f, 0), return; end
        saveFile = fullfile(p, f);
        elec_xyz    = XYZ;                               %#ok<NASGU>
        elec_vertex = VTX;                               %#ok<NASGU>
        elec_label  = names(:);                          %#ok<NASGU>
        elec_unit   = 'mm';                              %#ok<NASGU>
        save(saveFile, 'elec_xyz', 'elec_vertex', 'elec_label', 'elec_unit');
        dirty = false;
        ok = true;
        updateStatus(sprintf('Saved %d electrodes to %s', sum(~isnan(VTX)), saveFile));
    end

    function loadInit(X0)
        if ischar(X0) || isa(X0, 'string')
            S0 = load(char(X0));
            if ~isfield(S0, 'elec_xyz')
                error('egi256_mark_electrodes:init', 'No variable elec_xyz in %s.', char(X0));
            end
            X0 = S0.elec_xyz;
        end
        if ~isnumeric(X0) || size(X0, 2) ~= 3 || size(X0, 1) > NE
            error('egi256_mark_electrodes:init', ...
                'Init must be a 258-by-3 matrix (NaN rows = not marked).');
        end
        ix = find(all(isfinite(X0), 2));
        if isempty(ix), return; end
        % Init may be in mm, cm or m (saves made before the mm change are in m):
        % keep the scale that puts the points on the mesh surface
        sc = [1 10 1000];
        vi = zeros(numel(ix), numel(sc));
        d2 = zeros(numel(ix), numel(sc));
        for is = 1:numel(sc)
            for ip = 1:numel(ix)
                [d2(ip, is), vi(ip, is)] = ...
                    min(sum(bsxfun(@minus, V, sc(is) * double(X0(ix(ip), :))).^2, 2));
            end
        end
        [~, is] = min(sum(sqrt(d2), 1));
        if sc(is) ~= 1
            fprintf('egi256_mark_electrodes: Init converted to mm (x%d).\n', sc(is));
        end
        for ip = 1:numel(ix)
            setElectrode(ix(ip), vi(ip, is));
        end
        worst = sqrt(max(d2(:, is)));
        if worst > 1e-6 * bbDiag
            warning('egi256_mark_electrodes:snap', ...
                'Init points were snapped to the nearest vertex (largest shift %.3g).', worst);
        end
        dirty = false;
    end

    function onClose(~, ~)
        if dirty
            q = questdlg('Save the electrode positions to a .mat file before closing?', ...
                'Close', 'Save', 'Close without saving', 'Cancel', 'Save');
            if isempty(q) || strcmp(q, 'Cancel'), return; end
            if strcmp(q, 'Save') && ~saveToFile(), return; end
        end
        pushToBase();
        if isgraphics(fig2), delete(fig2); end
        if isgraphics(fig3), delete(fig3); end
    end

end   % ===================== end of main function =====================


% =====================================================================
% Local helper functions
% =====================================================================
function n = parseElectrode(s)
% '33', 'E33', '257', 'Cz', 'VREF', '258', 'COM' -> electrode index (or [])
n = [];
s = lower(strtrim(char(s)));
switch s
    case {'cz', 'vref', 'ref'},    n = 257; return;
    case {'com', 'gnd', 'ground'}, n = 258; return;
end
if numel(s) > 1 && s(1) == 'e', s = s(2:end); end
v = str2double(s);
if isscalar(v) && isfinite(v) && v == round(v) && v >= 1 && v <= 258
    n = v;
end
end

function vn = vertexNormals(V, F)
% area-weighted vertex normals, oriented away from the mesh centre
fn = cross(V(F(:, 2), :) - V(F(:, 1), :), V(F(:, 3), :) - V(F(:, 1), :), 2);
vn = zeros(size(V));
for c = 1:3
    vn(:, c) = accumarray(F(:), repmat(fn(:, c), 3, 1), [size(V, 1) 1]);
end
len = sqrt(sum(vn.^2, 2));
len(len == 0) = 1;
vn = bsxfun(@rdivide, vn, len);
c0 = mean(V(unique(F(:)), :), 1);
if sum(sum(vn .* bsxfun(@minus, V, c0), 2)) < 0
    vn = -vn;
end
end

function L = maxEdgeLength(V, F)
L = 0;
for c = 1:3
    a = F(:, c);
    b = F(:, mod(c, 3) + 1);
    L = max(L, sqrt(max(sum((V(a, :) - V(b, :)).^2, 2))));
end
end

function v = rotateVector(v, k, a)
% rotate row vector v about unit axis k by a degrees (Rodrigues)
v = v * cosd(a) + cross(k, v) * sind(a) + k * dot(k, v) * (1 - cosd(a));
end

function [V, F] = meshFromStruct(S)
vNames = {'Vertices', 'vertices', 'pos', 'pnt', 'vert'};
fNames = {'Faces', 'faces', 'tri', 'face'};
V = [];
F = [];
for k = 1:numel(vNames)
    if isfield(S, vNames{k}), V = S.(vNames{k}); break; end
end
for k = 1:numel(fNames)
    if isfield(S, fNames{k}), F = S.(fNames{k}); break; end
end
if isempty(V) || isempty(F)
    error('egi256_mark_electrodes:input', ...
        'The struct needs vertex and face fields (Vertices/Faces, pos/tri, ...).');
end
end

function [V, F] = demoHead()
% synthetic head (ellipsoid with nose and ears), z up, nose towards +y
[x, y, z] = meshgrid(linspace(-125, 125, 64));
f = (x / 80).^2 + (y / 100).^2 + (z / 92).^2 ...
    - 0.45 * exp(-((x / 13).^2 + ((y - 98) / 14).^2 + ((z + 8) / 20).^2)) ...
    - 0.30 * exp(-(((abs(x) - 82) / 9).^2 + (y / 14).^2 + (z / 20).^2));
fv = isosurface(x, y, z, f, 1);
V = fv.vertices;
F = fv.faces;
end

function P = egi256Layout2D()
%EGI256LAYOUT2D  2-D sensor map of the EGI HydroCel GSN-256.
%   P(n,:) = [x y] of electrode n: rows 1-256 = E1-E256, 257 = Cz (VREF), 258 = COM.
%   Digitised from the standard EGI 2-D map (the HydroCel 256 figure);
%   units: 1 = 400 px of that figure, Cz at the origin, nose towards +y,
%   subject's right towards +x.
P = [ ...
      0.439   0.466   % E1
      0.344   0.466   % E2
      0.256   0.446   % E3
      0.184   0.414   % E4
      0.119   0.359   % E5
      0.084   0.289   % E6
      0.039   0.221   % E7
      0.001   0.149   % E8
     -0.039   0.056   % E9
      0.326   0.586   % E10
      0.234   0.559   % E11
      0.161   0.511   % E12
      0.096   0.454   % E13
      0.039   0.386   % E14
      0.001   0.301   % E15
     -0.044   0.221   % E16
     -0.071   0.126   % E17
      0.199   0.659   % E18
      0.126   0.606   % E19
      0.056   0.541   % E20
      0.001   0.471   % E21
     -0.044   0.386   % E22
     -0.089   0.289   % E23
     -0.114   0.181   % E24
      0.069   0.699   % E25
     -0.004   0.626   % E26
     -0.061   0.541   % E27
     -0.101   0.454   % E28
     -0.124   0.356   % E29
     -0.154   0.246   % E30
     -0.004   0.784   % E31
     -0.071   0.699   % E32
     -0.131   0.606   % E33
     -0.166   0.509   % E34
     -0.189   0.414   % E35
     -0.191   0.314   % E36
     -0.204   0.659   % E37
     -0.239   0.559   % E38
     -0.261   0.446   % E39
     -0.271   0.341   % E40
     -0.254   0.246   % E41
     -0.206   0.184   % E42
     -0.166   0.116   % E43
     -0.124   0.049   % E44
     -0.064  -0.026   % E45
     -0.331   0.586   % E46
     -0.349   0.466   % E47
     -0.349   0.359   % E48
     -0.336   0.244   % E49
     -0.301   0.156   % E50
     -0.244   0.094   % E51
     -0.189   0.024   % E52
     -0.121  -0.051   % E53
     -0.444   0.466   % E54
     -0.439   0.341   % E55
     -0.419   0.229   % E56
     -0.379   0.129   % E57
     -0.326   0.061   % E58
     -0.256  -0.004   % E59
     -0.184  -0.076   % E60
     -0.534   0.301   % E61
     -0.499   0.184   % E62
     -0.451   0.084   % E63
     -0.391   0.009   % E64
     -0.326  -0.036   % E65
     -0.244  -0.104   % E66
     -0.621   0.241   % E67
     -0.581   0.114   % E68
     -0.526   0.009   % E69
     -0.456  -0.056   % E70
     -0.386  -0.104   % E71
     -0.314  -0.129   % E72
     -0.716   0.164   % E73
     -0.504  -0.139   % E74
     -0.434  -0.189   % E75
     -0.351  -0.216   % E76
     -0.274  -0.216   % E77
     -0.209  -0.184   % E78
     -0.144  -0.156   % E79
     -0.081  -0.124   % E80
      0.001  -0.079   % E81
     -0.786   0.009   % E82
     -0.544  -0.241   % E83
     -0.469  -0.289   % E84
     -0.381  -0.311   % E85
     -0.304  -0.306   % E86
     -0.231  -0.291   % E87
     -0.154  -0.254   % E88
     -0.084  -0.214   % E89
      0.001  -0.159   % E90
     -0.846  -0.116   % E91
     -0.764  -0.216   % E92
     -0.686  -0.306   % E93
     -0.589  -0.339   % E94
     -0.494  -0.389   % E95
     -0.404  -0.411   % E96
     -0.319  -0.406   % E97
     -0.236  -0.381   % E98
     -0.166  -0.341   % E99
     -0.084  -0.296   % E100
     -0.001  -0.314   % E101
     -0.794  -0.366   % E102
     -0.699  -0.434   % E103
     -0.599  -0.481   % E104
     -0.504  -0.511   % E105
     -0.401  -0.526   % E106
     -0.306  -0.519   % E107
     -0.221  -0.486   % E108
     -0.149  -0.446   % E109
     -0.084  -0.386   % E110
     -0.711  -0.571   % E111
     -0.604  -0.611   % E112
     -0.491  -0.639   % E113
     -0.386  -0.644   % E114
     -0.289  -0.626   % E115
     -0.196  -0.591   % E116
     -0.119  -0.539   % E117
     -0.054  -0.474   % E118
     -0.001  -0.399   % E119
     -0.584  -0.751   % E120
     -0.469  -0.764   % E121
     -0.361  -0.759   % E122
     -0.254  -0.734   % E123
     -0.159  -0.686   % E124
     -0.069  -0.631   % E125
     -0.001  -0.554   % E126
      0.046  -0.474   % E127
      0.079  -0.386   % E128
      0.079  -0.299   % E129
      0.076  -0.214   % E130
      0.079  -0.124   % E131
      0.061  -0.026   % E132
     -0.421  -0.896   % E133
     -0.299  -0.879   % E134
     -0.191  -0.839   % E135
     -0.096  -0.784   % E136
     -0.001  -0.711   % E137
      0.064  -0.631   % E138
      0.111  -0.539   % E139
      0.144  -0.446   % E140
      0.159  -0.341   % E141
      0.149  -0.251   % E142
      0.139  -0.154   % E143
      0.119  -0.051   % E144
     -0.226  -0.991   % E145
     -0.119  -0.939   % E146
     -0.001  -0.871   % E147
      0.091  -0.784   % E148
      0.151  -0.686   % E149
      0.191  -0.591   % E150
      0.216  -0.486   % E151
      0.229  -0.381   % E152
      0.224  -0.289   % E153
      0.204  -0.184   % E154
      0.179  -0.076   % E155
      0.114  -0.939   % E156
      0.186  -0.839   % E157
      0.249  -0.734   % E158
      0.281  -0.626   % E159
      0.299  -0.519   % E160
      0.311  -0.406   % E161
      0.301  -0.304   % E162
      0.269  -0.216   % E163
      0.241  -0.104   % E164
      0.221  -0.991   % E165
      0.296  -0.879   % E166
      0.356  -0.759   % E167
      0.381  -0.644   % E168
      0.394  -0.526   % E169
      0.399  -0.409   % E170
      0.376  -0.309   % E171
      0.346  -0.216   % E172
      0.311  -0.126   % E173
      0.416  -0.896   % E174
      0.464  -0.764   % E175
      0.484  -0.639   % E176
      0.496  -0.511   % E177
      0.489  -0.389   % E178
      0.464  -0.289   % E179
      0.429  -0.189   % E180
      0.381  -0.104   % E181
      0.321  -0.034   % E182
      0.254  -0.004   % E183
      0.184   0.026   % E184
      0.116   0.049   % E185
      0.036   0.059   % E186
      0.576  -0.751   % E187
      0.599  -0.611   % E188
      0.594  -0.481   % E189
      0.584  -0.339   % E190
      0.536  -0.241   % E191
      0.499  -0.139   % E192
      0.451  -0.056   % E193
      0.389   0.011   % E194
      0.321   0.061   % E195
      0.241   0.094   % E196
      0.161   0.119   % E197
      0.071   0.126   % E198
      0.706  -0.571   % E199
      0.694  -0.434   % E200
      0.679  -0.306   % E201
      0.521   0.011   % E202
      0.446   0.086   % E203
      0.374   0.129   % E204
      0.296   0.159   % E205
      0.201   0.186   % E206
      0.109   0.181   % E207
      0.789  -0.366   % E208
      0.759  -0.216   % E209
      0.576   0.114   % E210
      0.494   0.186   % E211
      0.411   0.231   % E212
      0.329   0.246   % E213
      0.249   0.246   % E214
      0.149   0.246   % E215
      0.841  -0.116   % E216
      0.781   0.009   % E217
      0.711   0.166   % E218
      0.616   0.241   % E219
      0.529   0.301   % E220
      0.431   0.344   % E221
      0.344   0.359   % E222
      0.266   0.344   % E223
      0.189   0.316   % E224
      0.606   0.341   % E225
      0.579   0.446   % E226
      0.694   0.311   % E227
      0.791   0.219   % E228
      0.864   0.119   % E229
      0.534   0.566   % E230
      0.664   0.479   % E231
      0.771   0.404   % E232
      0.866   0.306   % E233
      0.454   0.704   % E234
      0.581   0.674   % E235
      0.699   0.606   % E236
      0.829   0.519   % E237
      0.334   0.824   % E238
      0.491   0.819   % E239
      0.634   0.776   % E240
     -0.339   0.826   % E241
     -0.496   0.819   % E242
     -0.639   0.774   % E243
     -0.456   0.704   % E244
     -0.586   0.674   % E245
     -0.701   0.606   % E246
     -0.834   0.519   % E247
     -0.539   0.566   % E248
     -0.669   0.479   % E249
     -0.776   0.401   % E250
     -0.871   0.306   % E251
     -0.581   0.446   % E252
     -0.611   0.341   % E253
     -0.699   0.309   % E254
     -0.794   0.216   % E255
     -0.866   0.116   % E256
      0.000   0.000   % Cz (VREF)
      0.001  -0.244   % COM
    ];
end

function P = egi256Dummies2D()
%EGI256DUMMIES2D  [x y] of the 11 dummy electrodes on the same 2-D map (display only).
%   Digitised from the empty octagons of the EGI 2-D figure, same units as egi256Layout2D.
P = [ ...
     -0.770   0.695   % upper left (above-left of 246)
      0.761   0.695   % upper right (above-right of 236)
     -0.925   0.547   % left (above-left of 247)
      0.917   0.547   % right (above-right of 237)
     -1.002   0.122   % far left (left of 256)
      0.995   0.121   % far right (right of 229)
     -0.647   0.070   % below-left of 68
      0.640   0.070   % below-right of 210
     -0.821  -0.497   % lower left (above-left of 111)
      0.812  -0.497   % lower right (above-right of 199)
     -0.001  -1.028   % bottom centre (below 146 and 156)
    ];
end