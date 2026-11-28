unit sw.minimap;

// 1:1 port of NativeJS/src/minimap.js
// The moving map in flight (port of src/minimap.rs): a rounded square of Esri
// imagery round the aircraft, north up or heading up, the aircraft's arrow in
// the middle, its track ahead, the airports near it (runways when zoomed in),
// the tuned NAV station, the line to the destination, a scale bar and the
// north chip. ` (Backquote) shows and hides it (bind.rs "minimap"); the mouse
// wheel over it zooms (3..17), a click on N turns it between north up and
// heading up, the grip at the top right resizes it (240..640 px), dragging
// the map moves it.
//
// Redrawn at most ten times a second; the tiles come through sw.worldmap's
// cache (the same imagery as the "Neue Szenerie" map and the terrain).
// Visibility, zoom, size and orientation are kept in localStorage (sw-map-*).
//
// omitted: the "plan" (road map) style with its own vector data, the
// landing guidance overlay (approach.rs), runway labels, label collision.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.worldmap;

const
  // zoom range (minimap.rs clamps 3..17)
  ZOOM_MIN = 3;
  ZOOM_MAX = 17;

type
  TMinimap = class
  public
    visible, headingUp, flying, dirty: Boolean;
    level: Integer;
    size: Float;
    since: Float;
    // the last state from update() (JS object), or null
    s: Variant;
    // [{a, x, y}] Mercator positions of the airport list, and the list they are of
    apts, aptsOf: Variant;
    el, openBtn, cv, ctx: Variant;
    img, lab: TTiles;
    pos: TFloatArray;
    dpr: Float;
    // parent: the element it goes into (document.body when null)
    constructor Create(parent: Variant);
    // move the lower left corner to [left, bottom] px, kept on screen
    procedure place(const p: TFloatArray);
    // show or hide (the ^ key, the × on the map, the map button)
    procedure toggle;
    // one zoom step in (+1) or out (-1)
    procedure zoom(d: Float);
    // north up <-> heading up
    procedure toggleUp;
    procedure resize(px: Float);
    procedure show;
    // in a flight or not: outside one the map is hidden
    procedure setFlying(&on: Boolean);
    // Each frame in flight. s: { lat, lon (deg), headingDeg, trackDeg, gsKt,
    // altFt, airports (sw.airports list), nav (sw.nav station or null),
    // destination ({lat, lon, ident?} or an airport, or null) }.
    procedure update(dt: Float; st: Variant);
    procedure draw;
    // the nearest coarser tile already loaded, stretched over this one
    procedure fallback(g: Variant; z, x, y: Integer; px, py, ts: Float);
  end;

// Ground metres per screen pixel at latitude `lat` (deg) and zoom `z` (Web Mercator, 256 px tiles).
function metersPerPx(lat, z: Float): Float;
// A scale bar no longer than `maxPx` pixels: {meters, px, label}
function scaleBar(mPerPx: Float; maxPx: Float = 70; inNm: Boolean = false): Variant;
// Where (lat, lon) lies on the map, in pixels from its centre (x right, y down).
function project(lat, lon, cx, cy, z: Float; angle: Float = 0): TFloatArray;
// Great-circle distance (m) between two points in degrees.
function distanceM(lat1, lon1, lat2, lon2: Float): Float;

implementation

const
  IMAGERY = 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  LABELS_URL = 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';
  TILE = 256;
  // imagery tiles stop at TZ_MAX and are scaled past it
  TZ_MAX = 17;
  SIZE_MIN = 240;
  SIZE_MAX = 640;
  NM = 1852;

function clamp(v, a, b: Float): Float; begin result := Min(Max(v, a), b); end;
function rad(d: Float): Float; begin result := (d * PI) / 180; end;
function SQRT2: Float; begin asm @result = Math.SQRT2; end; end;

// ---------------------------------------------------------------- pure helpers
function metersPerPx(lat, z: Float): Float;
begin
  result := (2 * PI * R * Cos(rad(lat))) / RT(TILE * Pow(2, z));
end;

function fmt3(v: Float): String;
begin
  asm @result = String(+(@v).toPrecision(3)).replace('.', ','); end;
end;

function scaleBar(mPerPx: Float; maxPx: Float = 70; inNm: Boolean = false): Variant;
begin
  var u: Float := 1;
  if inNm then u := NM;
  var most := (mPerPx * maxPx) / u;
  var p := Pow(10, Floor(Log10F(most)));
  var stp := p;
  var ks: TFloatArray := [5, 2, 1];
  for var k in ks do
    if k * p <= most then
    begin
      stp := k * p;
      break;
    end;
  var meters := stp * u;
  var lbl: String;
  if inNm then lbl := fmt3(stp) + ' NM'
  else if meters >= 1000 then lbl := fmt3(meters / 1000) + ' km'
  else lbl := fmt3(meters) + ' m';
  result := O(['meters', meters, 'px', meters / mPerPx, 'label', lbl]);
end;

function project(lat, lon, cx, cy, z: Float; angle: Float = 0): TFloatArray;
begin
  var m := toMerc(lat, lon);
  var dx := m[0] - cx;
  dx := dx - MathRound(dx); // the copy nearest across the date line
  var sc := TILE * Pow(2, z);
  var px := dx * sc; var py := (m[1] - cy) * sc;
  var c := Cos(angle); var sn := Sin(angle);
  result := [c * px - sn * py, sn * px + c * py];
end;

function distanceM(lat1, lon1, lat2, lon2: Float): Float;
begin
  var a := Pow(Sin(rad(lat2 - lat1) / 2), 2) + Cos(rad(lat1)) * Cos(rad(lat2)) * Pow(Sin(rad(lon2 - lon1) / 2), 2);
  result := 2 * R * ArcSin(Min(1, Sqrt(a)));
end;

// ---------------------------------------------------------------- the map
function storeGet(const k: String; d: Variant): Variant;
begin
  asm
    try {
      const v = localStorage.getItem(@k);
      @result = v === null ? @d : v;
    } catch (e) {
      @result = @d;
    }
  end;
end;

procedure storeSet(const k: String; v: Variant);
begin
  asm
    try {
      localStorage.setItem(@k, String(@v));
    } catch (e) {}
  end;
end;

function numOr(v: Variant; d: Float): Float;
begin
  var x := JNum(v);
  if (x = 0) or IsNaNJS(x) then result := d else result := x;
end;

function boxProc(p: procedure (e: Variant)): Variant;
begin
  asm @result = @p; end;
end;

// a zoom button's click (a function per button: closures in a loop share their variables)
function zoomClick(m: TMinimap; d: Float): Variant;
begin
  var p := procedure begin m.zoom(d); end;
  asm @result = @p; end;
end;

constructor TMinimap.Create(parent: Variant);
var
  me: TMinimap;
  grip, gMove, gUp, cMove, cUp: Variant;
begin
  if IsNullish(parent) then parent := JDoc.body;
  me := Self;
  visible := JStr(storeGet('sw-map-on', '1')) = '1';
  level := Round(clamp(numOr(storeGet('sw-map-zoom', 11), 11), ZOOM_MIN, ZOOM_MAX));
  size := clamp(numOr(storeGet('sw-map-size', 280), 280), SIZE_MIN, SIZE_MAX);
  headingUp := JStr(storeGet('sw-map-up', 'north')) = 'heading';
  flying := false; // set by update(); hidden outside a flight
  since := 1; // seconds since the last redraw
  dirty := true;
  s := JNull;
  apts := JNull;
  aptsOf := JNull;

  var e := JDoc.createElement('div');
  e.id := 'minimap';
  e.innerHTML := '<canvas></canvas><button type="button" class="mm-n" title="Norden oben / Kurs oben">N</button><span class="mm-grip" title="Größe ändern"></span><button type="button" class="mm-x" title="Karte ausblenden (Taste ^)" aria-label="Karte ausblenden">×</button><span class="mm-zoom"><button type="button" data-z="1" title="Vergrößern">+</button><button type="button" data-z="-1" title="Verkleinern">−</button></span>';
  parent.append(e);
  el := e;
  // the small button that brings a hidden map back
  var op := JDoc.createElement('button');
  op.type := 'button';
  op.id := 'mm-open';
  op.title := 'Karte einblenden (Taste ^)';
  op.setAttribute('aria-label', 'Karte einblenden');
  op.innerHTML := '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"><path d="M3 6l6-2 6 2 6-2v14l-6 2-6-2-6 2z"/><path d="M9 4v14M15 6v14"/></svg>';
  op.hidden := true;
  for var ev in ['pointerdown', 'mousedown', 'click'] do op.addEventListener(ev, procedure (x: Variant) begin x.stopPropagation(); end);
  op.onclick := procedure begin me.toggle; end;
  parent.append(op);
  openBtn := op;
  cv := e.querySelector('canvas');
  ctx := cv.getContext('2d');
  var redraw := procedure begin me.dirty := true; end;
  img := TTiles.Create(IMAGERY, redraw, 300);
  lab := TTiles.Create(LABELS_URL, redraw, 300);

  // nothing done here may reach the cockpit or turn the view
  for var ev in ['pointerdown', 'mousedown', 'click', 'contextmenu'] do e.addEventListener(ev, procedure (x: Variant) begin x.stopPropagation(); end);
  e.addEventListener('wheel', procedure (x: Variant)
    begin
      x.preventDefault();
      x.stopPropagation();
      if JNum(x.deltaY) < 0 then me.zoom(1) else me.zoom(-1);
    end, O(['passive', false]));
  e.querySelector('.mm-n').onclick := procedure begin me.toggleUp; end;
  e.querySelector('.mm-x').onclick := procedure begin me.toggle; end;
  var zb := e.querySelectorAll('.mm-zoom button');
  for var i := 0 to ArrLen(zb) - 1 do
  begin
    var b := zb[i];
    b.onclick := zoomClick(me, JNum(b.dataset.z));
  end;
  // resizing from the upper right corner; the lower left stays put
  grip := e.querySelector('.mm-grip');
  grip.addEventListener('pointerdown', procedure (x: Variant)
    begin
      x.preventDefault();
      grip.setPointerCapture(x.pointerId);
      var x0 := JNum(x.clientX); var y0 := JNum(x.clientY); var s0 := me.size;
      gMove := boxProc(procedure (m: Variant) begin me.resize(s0 + RT((JNum(m.clientX) - x0) - (JNum(m.clientY) - y0)) * 0.5); end);
      gUp := boxProc(procedure (m: Variant)
        begin
          grip.removeEventListener('pointermove', gMove);
          grip.removeEventListener('pointerup', gUp);
          storeSet('sw-map-size', MathRound(me.size));
        end);
      grip.addEventListener('pointermove', gMove);
      grip.addEventListener('pointerup', gUp);
    end);
  // dragging the map itself moves it; its lower left corner is kept (sw-map-pos)
  var ps := storeGet('sw-map-pos', '');
  var pp: TFloatArray := [];
  var parts: Variant;
  asm @parts = String(@ps).split(','); end;
  for var i := 0 to ArrLen(parts) - 1 do pp.Add(JNum(parts[i]));
  var okp := pp.Length = 2;
  for var q in pp do if not IsFiniteJS(q) then okp := false;
  if okp then pos := pp else pos := [16.0, 96.0];
  cv.addEventListener('pointerdown', procedure (x: Variant)
    begin
      if JNum(x.button) <> 0 then exit;
      x.preventDefault();
      me.cv.setPointerCapture(x.pointerId);
      var x0 := JNum(x.clientX); var y0 := JNum(x.clientY); var p0 := me.pos;
      me.el.classList.add('mm-drag');
      cMove := boxProc(procedure (m: Variant) begin me.place([p0[0] + JNum(m.clientX) - x0, p0[1] - (JNum(m.clientY) - y0)]); end);
      cUp := boxProc(procedure (m: Variant)
        begin
          me.cv.removeEventListener('pointermove', cMove);
          me.cv.removeEventListener('pointerup', cUp);
          me.cv.removeEventListener('pointercancel', cUp);
          me.el.classList.remove('mm-drag');
          storeSet('sw-map-pos', JStr(MathRound(me.pos[0])) + ',' + JStr(MathRound(me.pos[1])));
        end);
      me.cv.addEventListener('pointermove', cMove);
      me.cv.addEventListener('pointerup', cUp);
      me.cv.addEventListener('pointercancel', cUp);
    end);
  resize(size);
  show;
end;

procedure TMinimap.place(const p: TFloatArray);
begin
  var W := JNum(OrElse(JWin.innerWidth, 1200)); var H := JNum(OrElse(JWin.innerHeight, 800));
  pos := [clamp(p[0], 0, Max(W - size, 0)), clamp(p[1], 0, Max(H - size, 0))];
  el.style.left := JStr(pos[0]) + 'px';
  el.style.bottom := JStr(pos[1]) + 'px';
  openBtn.style.left := JStr(pos[0]) + 'px';
  openBtn.style.bottom := JStr(pos[1]) + 'px';
end;

// ---------------------------------------------------------------- controls
procedure TMinimap.toggle;
begin
  visible := not visible;
  if visible then storeSet('sw-map-on', '1') else storeSet('sw-map-on', '0');
  show;
end;

procedure TMinimap.zoom(d: Float);
begin
  level := Round(clamp(level + MathSign(d), ZOOM_MIN, ZOOM_MAX));
  storeSet('sw-map-zoom', level);
  dirty := true;
end;

procedure TMinimap.toggleUp;
begin
  headingUp := not headingUp;
  if headingUp then storeSet('sw-map-up', 'heading') else storeSet('sw-map-up', 'north');
  dirty := true;
end;

procedure TMinimap.resize(px: Float);
begin
  size := clamp(px, SIZE_MIN, Min(SIZE_MAX, Max(SIZE_MIN, JNum(OrElse(JWin.innerHeight, 800)) - 160)));
  // (JS a = b = x assigns b first)
  el.style.height := JStr(size) + 'px';
  el.style.width := JStr(size) + 'px';
  var d := Min(JNum(OrElse(JWin.devicePixelRatio, 1)), 2);
  cv.height := MathRound(size * d);
  cv.width := MathRound(size * d);
  dpr := d;
  dirty := true;
  if pos.Length > 0 then place(pos);
end;

procedure TMinimap.show;
begin
  el.hidden := not (visible and flying);
  openBtn.hidden := not ((not visible) and flying);
end;

procedure TMinimap.setFlying(&on: Boolean);
begin
  if flying = &on then exit;
  flying := &on;
  show;
end;

procedure TMinimap.update(dt: Float; st: Variant);
begin
  setFlying(true);
  s := st;
  if Truthy(st.airports) and not SameValue(st.airports, aptsOf) then
  begin
    aptsOf := st.airports;
    // big ones last, so they draw on top
    apts := NewArr;
    for var i := 0 to ArrLen(st.airports) - 1 do
    begin
      var a := st.airports[i];
      var m := toMerc(JNum(a.lat), JNum(a.lon));
      apts.push(O(['a', a, 'x', m[0], 'y', m[1]]));
    end;
    apts.sort(lambda (p, q: Variant): Float => JNum(p.a.kind) - JNum(q.a.kind));
  end;
  since := since + dt;
  if Truthy(el.hidden) then exit;
  // at most ten times a second (the aircraft moves on; tiles arriving count too)
  if since < 0.1 then exit;
  since := 0;
  draw;
  dirty := false;
end;

// ---------------------------------------------------------------- drawing
procedure TMinimap.draw;
var
  g: Variant;
  half, angle, cx, cy, W: Float;
  z: Integer;
begin
  var st := s;
  if not Truthy(st) then exit;
  g := ctx;
  W := size;
  g.setTransform(dpr, 0, 0, dpr, 0, 0);
  g.fillStyle := '#0d1a24';
  g.fillRect(0, 0, W, W);
  var cm := toMerc(JNum(st.lat), JNum(st.lon));
  cx := cm[0]; cy := cm[1];
  z := level;
  if headingUp then angle := -rad(JNum(Coalesce(st.headingDeg, 0))) else angle := 0;
  half := W / 2;

  // imagery: the tiles covering the turned square, coarser ones where finer are not in yet
  var tz := Min(z, TZ_MAX);
  var k := Pow(2, z - tz); // screen pixels per tile pixel past TZ_MAX
  var n := Round(Pow(2, tz));
  var reach := (half * SQRT2) / (TILE * k); // in tiles
  var tx := cx * n; var ty := cy * n;
  img.&begin;
  lab.&begin;
  g.save();
  g.translate(half, half);
  g.rotate(angle);
  var ts := TILE * k;
  var showLabels := z <= 13;
  for var y := Floor(ty - reach) to Floor(ty + reach) do
  begin
    if (y < 0) or (y >= n) then continue;
    for var x := Floor(tx - reach) to Floor(tx + reach) do
    begin
      var xw := ((x mod n) + n) mod n;
      var px := (x - tx) * ts; var py := (y - ty) * ts;
      var im := img.get(tz, xw, y);
      if Truthy(im) then g.drawImage(im, px, py, ts + 0.5, ts + 0.5)
      else fallback(g, tz, xw, y, px, py, ts);
      if showLabels then
      begin
        var lb := lab.get(tz, xw, y);
        if Truthy(lb) then g.drawImage(lb, px, py, ts + 0.5, ts + 0.5);
      end;
    end;
  end;
  img.prune;
  lab.prune;
  g.restore();

  var atp := function (lat, lon: Float): TFloatArray
    begin
      var p := project(lat, lon, cx, cy, z, angle);
      result := [half + p[0], half + p[1]];
    end;
  var inside := lambda (const p: TFloatArray; m: Float): Boolean => (p[0] > -m) and (p[0] < W + m) and (p[1] > -m) and (p[1] < W + m);
  g.lineCap := 'round';
  g.lineJoin := 'round';
  g.font := '600 11px system-ui, sans-serif';
  g.textAlign := 'center';
  g.textBaseline := 'middle';
  var halo := procedure (const text: String; x, y: Float; const col: String)
    begin
      g.lineWidth := 3;
      g.strokeStyle := 'rgba(0,0,0,0.75)';
      g.strokeText(text, x, y);
      g.fillStyle := col;
      g.fillText(text, x, y);
    end;

  // the destination: a magenta line to it, its distance
  var dst := st.destination;
  if Truthy(dst) and IsFiniteJS(dst.lat) then
  begin
    var p := atp(JNum(dst.lat), JNum(dst.lon));
    g.strokeStyle := 'rgba(255, 80, 230, 0.9)';
    g.lineWidth := 2.5;
    g.beginPath();
    g.moveTo(half, half);
    g.lineTo(p[0], p[1]);
    g.stroke();
    if inside(p, -8) then
    begin
      g.beginPath();
      g.arc(p[0], p[1], 7, 0, PI * 2);
      g.stroke();
    end;
    var nmv := distanceM(JNum(st.lat), JNum(st.lon), JNum(dst.lat), JNum(dst.lon)) / NM;
    var lp: TFloatArray;
    if inside(p, -20) then lp := [p[0], p[1] - 16] else lp := [half + (p[0] - half) * 0.35, half + (p[1] - half) * 0.35 - 12];
    var txt := '';
    if Truthy(dst.ident) then txt := JStr(dst.ident) + ' ';
    if nmv < 10 then txt := txt + StrReplace(Fixed(nmv, 1), '.', ',') else txt := txt + Fixed(nmv, 0);
    halo(txt + ' NM', lp[0], lp[1], '#ffb3f3');
  end;

  // airports (and their runways when zoomed in)
  if Truthy(apts) then
  begin
    var mpp := TILE * Pow(2, z);
    var span := (half * SQRT2 + 20) / mpp;
    var pad := span;
    for var i := 0 to ArrLen(apts) - 1 do
    begin
      var ent := apts[i];
      var a := ent.a;
      var dx := JNum(ent.x) - cx;
      dx := dx - MathRound(dx);
      if (Abs(dx) > pad) or (Abs(JNum(ent.y) - cy) > pad) then continue;
      var kind := JNum(a.kind);
      if (kind = 0) and (z < 9) then continue;
      if (kind = 1) and (z < 7) then continue;
      if (kind = 2) and (z < 5) then continue;
      var p := atp(JNum(a.lat), JNum(a.lon));
      if not inside(p, 10) then continue;
      var col: String;
      if kind = 2 then col := '#4fa8ff' else if kind = 1 then col := '#9fd0ff' else col := '#e8eef5';
      if z >= 11 then
      begin
        g.strokeStyle := 'rgba(0,0,0,0.6)';
        if z >= 13 then g.lineWidth := 6 else g.lineWidth := 4;
        var segs: array of TFloatArray := [];
        for var j := 0 to ArrLen(a.rwys) - 1 do
        begin
          var rw := a.rwys[j];
          if Truthy(rw.pos[0]) and Truthy(rw.pos[1]) then
          begin
            var p0 := atp(JNum(rw.pos[0][0]), JNum(rw.pos[0][1]));
            var p1 := atp(JNum(rw.pos[1][0]), JNum(rw.pos[1][1]));
            segs.Add([p0[0], p0[1], p1[0], p1[1]]);
          end;
        end;
        for var sg in segs do
        begin
          g.beginPath();
          g.moveTo(sg[0], sg[1]);
          g.lineTo(sg[2], sg[3]);
          g.stroke();
        end;
        g.strokeStyle := '#f2f5f8';
        if z >= 13 then g.lineWidth := 3.5 else g.lineWidth := 2;
        for var sg in segs do
        begin
          g.beginPath();
          g.moveTo(sg[0], sg[1]);
          g.lineTo(sg[2], sg[3]);
          g.stroke();
        end;
      end;
      if z < 13 then
      begin
        var rr: Float;
        if kind = 2 then rr := 4.5 else if kind = 1 then rr := 3.5 else rr := 2.6;
        g.beginPath();
        g.arc(p[0], p[1], rr, 0, PI * 2);
        g.fillStyle := col;
        g.fill();
        g.lineWidth := 1.2;
        g.strokeStyle := 'rgba(0,0,0,0.7)';
        g.stroke();
      end;
      if ((kind = 2) and (z >= 6)) or ((kind = 1) and (z >= 9)) or (z >= 11) then
      begin
        var off: Float := 11;
        if z >= 13 then off := -14;
        halo(JStr(a.ident), p[0], p[1] + off, col);
      end;
    end;
  end;

  // the tuned NAV station: a VOR's hexagon, an ILS's localiser feather
  var stn := st.nav;
  if Truthy(stn) and IsFiniteJS(stn.lat) then
  begin
    var p := atp(JNum(stn.lat), JNum(stn.lon));
    if inside(p, 12) then
    begin
      g.strokeStyle := '#61d8e8';
      g.lineWidth := 2;
      g.beginPath();
      for var i := 0 to 6 do
      begin
        var a := (i / 6) * PI * 2;
        var qx := p[0] + Cos(a) * 7; var qy := p[1] + Sin(a) * 7;
        if i > 0 then g.lineTo(qx, qy) else g.moveTo(qx, qy);
      end;
      g.stroke();
      if IsFiniteJS(stn.course) then
      begin
        // the localiser's centreline back from the far end, 10 NM
        var c := rad(JNum(stn.course)) + angle;
        var len := (10 * NM) / metersPerPx(JNum(st.lat), z);
        g.setLineDash(Arr([6, 5]));
        g.beginPath();
        g.moveTo(p[0], p[1]);
        g.lineTo(p[0] - Sin(c) * len, p[1] + Cos(c) * len);
        g.stroke();
        g.setLineDash(NewArr);
      end;
      halo(JStr(OrElse(stn.ident, '')), p[0], p[1] - 15, '#61d8e8');
    end;
  end;

  // the track ahead: where the aircraft is in two minutes
  var gs := JNum(Coalesce(st.gsKt, 0));
  if (gs > 20) and IsFiniteJS(st.trackDeg) then
  begin
    var len := Min((gs * NM * 2) / 60 / metersPerPx(JNum(st.lat), z), W);
    var t := rad(JNum(st.trackDeg)) + angle;
    g.strokeStyle := 'rgba(255,255,255,0.85)';
    g.lineWidth := 2;
    g.setLineDash(Arr([7, 6]));
    g.beginPath();
    g.moveTo(half, half);
    g.lineTo(half + Sin(t) * len, half - Cos(t) * len);
    g.stroke();
    g.setLineDash(NewArr);
  end;

  // the aircraft (minimap.rs `arrow`)
  begin
    var h := rad(JNum(Coalesce(st.headingDeg, 0))) + angle;
    var ar: TFloatArray := [0, -12, 8.5, 9, 0, 4.5, -8.5, 9];
    g.beginPath();
    for var i := 0 to 3 do
    begin
      var x := ar[2 * i]; var y := ar[2 * i + 1];
      var qx := half + Cos(h) * x - Sin(h) * y; var qy := half + Sin(h) * x + Cos(h) * y;
      if i > 0 then g.lineTo(qx, qy) else g.moveTo(qx, qy);
    end;
    g.closePath();
    g.lineWidth := 3;
    g.strokeStyle := 'rgba(0,0,0,0.6)';
    g.stroke();
    g.fillStyle := '#fff';
    g.fill();
  end;

  // the scale bar on a chip
  begin
    var sb := scaleBar(metersPerPx(JNum(st.lat), z), 60, true);
    var y := W - 22;
    g.fillStyle := 'rgba(0,0,0,0.6)';
    var cw := 78; var ch := 26;
    g.beginPath();
    if Truthy(g.roundRect) then g.roundRect(half - cw / 2, y - ch / 2, cw, ch, 6) else g.rect(half - cw / 2, y - ch / 2, cw, ch);
    g.fill();
    g.fillStyle := '#fff';
    g.fillText(sb.label, half, y - 3);
    g.strokeStyle := '#fff';
    g.lineWidth := 1.5;
    g.beginPath();
    g.moveTo(half - JNum(sb.px) / 2, y + 7);
    g.lineTo(half + JNum(sb.px) / 2, y + 7);
    g.stroke();
  end;

  // the N chip sits on the rim at north
  var nb := el.querySelector('.mm-n');
  var r := half - 18;
  nb.style.left := JStr(half + Sin(angle) * r - 11) + 'px';
  nb.style.top := JStr(half - Cos(angle) * r - 11) + 'px';
end;

procedure TMinimap.fallback(g: Variant; z, x, y: Integer; px, py, ts: Float);
begin
  var up := 1;
  while (up <= 4) and (z - up >= 0) do
  begin
    var f := Round(Pow(2, up));
    var im := img.peek(z - up, Floor(x / f), Floor(y / f));
    if Truthy(im) then
    begin
      var sx := ((x mod f) / f) * TILE; var sy := ((y mod f) / f) * TILE; var sw := TILE / f;
      g.drawImage(im, sx, sy, sw, sw, px, py, ts + 0.5, ts + 0.5);
      exit;
    end;
    up := up + 1;
  end;
end;

end.
