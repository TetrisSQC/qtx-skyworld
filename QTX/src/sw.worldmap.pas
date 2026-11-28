unit sw.worldmap;

// 1:1 port of NativeJS/src/worldmap.js
// The world map of the "Neue Szenerie" pane (menu.rs "the planet itself is
// the map", in 2D): a Web-Mercator canvas of Esri imagery with borders and
// place names over it, the airports by size, the day/night line, a click to
// pick an airport or any point to start from. No library: tiles are drawn
// straight onto a 2D canvas, redrawn only when something changed.
// Airports, the selection, the free start point and the route are JS objects (Variant).

interface

uses
  qtx.sysutils, sw.js, sw.math;

type
  TTileLoaded = procedure;

  // a small cache of tile images (least recently used go first)
  TTiles = class
  public
    url: String;
    onLoad: TTileLoaded;
    max: Integer;
    // key -> {img, ok, err, gen}
    map: Variant;
    gen: Integer;
    constructor Create(const aurl: String; aonLoad: TTileLoaded; amax: Integer = 400);
    // start a frame: tiles asked for from here on are the wanted ones
    procedure &begin;
    // drop the downloads no longer wanted (a fly-over leaves hundreds queued)
    procedure prune;
    function get(z, x, y: Integer): Variant;
    // a loaded image only, without asking for it
    function peek(z, x, y: Integer): Variant;
  end;

  TWorldMap = class
  public
    cv, ctx, opts: Variant;
    cx, cy, z: Float;
    // [{a, x, y}]
    apts: Variant;
    sel, point, hover, route, anim: Variant;
    hoverPx: Variant;
    labels, dirty: Boolean;
    img, lab: TTiles;
    // canvas: the map's canvas; opts.onAirport(apt), opts.onPoint(lat, lon),
    // opts.onHeading(deg), opts.sun(): [lat, lon] of the subsolar point in degrees, or null
    constructor Create(canvas, aopts: Variant);
    procedure invalidate;
    // the airports (sw.airports) with their Mercator positions, big ones last so they draw on top
    procedure setAirports(aapts: Variant);
    procedure select(apt: Variant; fly: Boolean = true);
    procedure setPoint(p: Variant);
    // a mission's route to draw; fit: zoom so it fills the view
    procedure setRoute(pts: Variant; fit: Boolean = true);
    // an animated move that frames all the points
    procedure fitTo(pts: Variant; ms: Float = 900);
    // an animated move to lat/lon at zoom az (zooms out on the way when far); NaN: the current zoom
    procedure flyTo(lat, lon: Float); overload;
    procedure flyTo(lat, lon, az: Float; ms: Float = 1300); overload;
    procedure step(t: Float);
    function size: TFloatArray;
    function scale: Float;
    function toScreen(x, y: Float): TFloatArray;
    function toMap(px, py: Float): TFloatArray;
    procedure zoomAt(px, py, dz: Float);
    procedure fix;
    procedure bind;
    // the heading arrow's tip of a free start is under (px, py)
    function onArrow(px, py: Float): Boolean;
    // airport tiers by zoom: large from the start, medium from 4.5, small from 7
    function minKind: Integer;
    // the airport drawn nearest to (px, py), within r pixels (null: none)
    function airportAt(px, py: Float; r: Float = 10): Variant;
    procedure hoverAt(px, py: Float);
    procedure clickAt(px, py: Float);
    procedure draw;
    // one tile layer at zoom tz, with coarser tiles under the ones still loading
    procedure layer(tiles: TTiles; tz: Integer; alpha: Float);
    // the night side, shaded where the sun is below the horizon (soft twilight band)
    procedure night(w, h: Float);
    procedure airports(w, h: Float);
    procedure drawRoute;
    procedure tag(const text: String; x, y, sz: Float; const bg: String);
    procedure marks;
  end;

// degrees -> Mercator 0..1 (x east, y down)
function toMerc(lat, lon: Float): TFloatArray;
// Mercator 0..1 -> degrees [lat, lon]
function fromMerc(x, y: Float): TFloatArray;

implementation

const
  TILE = 256;
  IMAGERY = 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  LABELS_URL = 'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';

function ZMIN: Float; begin result := 1.5; end;
function ZMAX: Float; begin result := 15; end;
function rad(d: Float): Float; begin result := (d * PI) / 180; end;
function deg(r: Float): Float; begin result := (r * 180) / PI; end;
function clamp(v, a, b: Float): Float; begin result := Min(Max(v, a), b); end;

function toMerc(lat, lon: Float): TFloatArray;
begin
  var l := clamp(rad(lat), -1.4844, 1.4844);
  result := [(lon + 180) / 360, (1 - AsinhF(Tan(l)) / PI) / 2];
end;

function fromMerc(x, y: Float): TFloatArray;
begin
  result := [deg(ArcTan(SinhF(PI * (1 - 2 * y)))), x * 360 - 180];
end;

function newImage: Variant;
begin
  asm @result = new Image(); end;
end;

function tileUrl(const u: String; z, x, y: Integer): String;
begin
  asm @result = (@u).replace('{z}', @z).replace('{x}', @x).replace('{y}', @y); end;
end;

{ TTiles }

constructor TTiles.Create(const aurl: String; aonLoad: TTileLoaded; amax: Integer = 400);
begin
  url := aurl;
  onLoad := aonLoad;
  max := amax;
  map := NewMap;
  gen := 0;
end;

procedure TTiles.&begin;
begin
  gen := gen + 1;
end;

procedure TTiles.prune;
begin
  var ents: Variant;
  var m := map;
  asm @ents = [...(@m).entries()]; end;
  for var i := 0 to ArrLen(ents) - 1 do
  begin
    var k := ents[i][0]; var t := ents[i][1];
    if Truthy(t.ok) or Truthy(t.err) or (Integer(t.gen) = gen) then continue;
    t.img.onload := JNull;
    t.img.src := '';
    map.delete(k);
  end;
end;

function TTiles.get(z, x, y: Integer): Variant;
begin
  var k := IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y);
  var t := map.get(k);
  if Truthy(t) then
  begin
    map.delete(k);
    map.set(k, t);
    t.gen := gen;
    if Truthy(t.ok) then exit(t.img) else exit(JNull);
  end;
  var im := newImage;
  var tt := O(['img', im, 'ok', false, 'gen', gen]);
  im.decoding := 'async';
  var me := Self;
  im.onload := procedure
    begin
      tt.ok := true;
      me.onLoad();
    end;
  im.onerror := procedure begin tt.err := true; end;
  im.src := tileUrl(url, z, x, y);
  map.set(k, tt);
  if JNum(map.size) > max then
  begin
    var old := map.keys().next().value;
    var o := map.get(old);
    o.img.onload := JNull;
    o.img.src := '';
    map.delete(old);
  end;
  result := JNull;
end;

function TTiles.peek(z, x, y: Integer): Variant;
begin
  var t := map.get(IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y));
  if Truthy(t) and Truthy(t.ok) then result := t.img else result := JNull;
end;

{ TWorldMap }

constructor TWorldMap.Create(canvas, aopts: Variant);
begin
  if IsNullish(aopts) then aopts := NewObj;
  cv := canvas;
  ctx := canvas.getContext('2d');
  opts := aopts;
  cx := 0.5; // view centre, Mercator
  cy := 0.36;
  z := 2.2;
  apts := NewArr;
  sel := JNull; // selected airport
  point := JNull; // {lat, lon, heading (deg)} of a free start
  hover := JNull;
  route := JNull; // [{lat, lon, kind: 'start'|'wp'|'goal', name, r?}] of a mission
  labels := true;
  dirty := true;
  anim := JNull;
  var me := Self;
  var redraw := procedure begin me.invalidate; end;
  img := TTiles.Create(IMAGERY, redraw);
  lab := TTiles.Create(LABELS_URL, redraw);
  bind;
  asm new ResizeObserver(() => (@redraw)()).observe(@canvas); end;
  var loop: procedure (t: Float);
  loop := procedure (t: Float)
    begin
      var lv: Variant;
      asm @lv = @loop; end;
      JWin.requestAnimationFrame(lv);
      if Truthy(me.anim) then me.step(t);
      var shown: Boolean;
      var c := me.cv;
      asm @shown = (@c).offsetParent !== null; end;
      if me.dirty and shown then me.draw;
    end;
  var lv0: Variant;
  asm @lv0 = @loop; end;
  JWin.requestAnimationFrame(lv0);
end;

procedure TWorldMap.invalidate;
begin
  dirty := true;
end;

procedure TWorldMap.setAirports(aapts: Variant);
begin
  apts := NewArr;
  for var i := 0 to ArrLen(aapts) - 1 do
  begin
    var a := aapts[i];
    var m := toMerc(JNum(a.lat), JNum(a.lon));
    apts.push(O(['a', a, 'x', m[0], 'y', m[1]]));
  end;
  apts.sort(function (p, q: Variant): Float
    begin
      var d := JNum(p.a.kind) - JNum(q.a.kind);
      if (d <> 0) and not IsNaNJS(d) then result := d else result := ArrLen(p.a.rwys) - ArrLen(q.a.rwys);
    end);
  invalidate;
end;

procedure TWorldMap.select(apt: Variant; fly: Boolean = true);
begin
  sel := apt;
  if Truthy(apt) then point := JNull;
  if Truthy(apt) and fly then
  begin
    var zz: Float := 12;
    if JNum(apt.kind) = 2 then zz := 11;
    flyTo(JNum(apt.lat), JNum(apt.lon), Max(z, zz));
  end;
  invalidate;
end;

procedure TWorldMap.setPoint(p: Variant);
begin
  point := p;
  if Truthy(p) then sel := JNull;
  invalidate;
end;

procedure TWorldMap.setRoute(pts: Variant; fit: Boolean = true);
begin
  if Truthy(pts) and (ArrLen(pts) > 0) then route := pts else route := JNull;
  if Truthy(route) and fit then fitTo(route);
  invalidate;
end;

procedure TWorldMap.fitTo(pts: Variant; ms: Float = 900);
begin
  var xs: TFloatArray := []; var ys: TFloatArray := [];
  for var i := 0 to ArrLen(pts) - 1 do
  begin
    var m := toMerc(JNum(pts[i].lat), JNum(pts[i].lon));
    xs.Add(m[0]);
    ys.Add(m[1]);
  end;
  var sz := size;
  var w := sz[0]; var h := sz[1];
  var xmax := MaxArr(xs); var xmin := MinArr(xs); var ymax := MaxArr(ys); var ymin := MinArr(ys);
  var dx := Max(xmax - xmin, 1e-6); var dy := Max(ymax - ymin, 1e-6);
  var ww := w; if ww = 0 then ww := 600;
  var hh := h; if hh = 0 then hh := 400;
  var zz := Log2F(Min(ww * 0.7 / (dx * TILE), hh * 0.7 / (dy * TILE)));
  var ll := fromMerc((xmax + xmin) / 2, (ymax + ymin) / 2);
  flyTo(ll[0], ll[1], clamp(zz, ZMIN, 13), ms);
end;

procedure TWorldMap.flyTo(lat, lon: Float);
begin
  flyTo(lat, lon, z, 1300);
end;

procedure TWorldMap.flyTo(lat, lon, az: Float; ms: Float = 1300);
begin
  var m := toMerc(lat, lon);
  var d := Hypot2(m[0] - cx, m[1] - cy) * Pow(2, z);
  anim := O(['t0', JNull, 'ms', ms, 'from', Arr([cx, cy, z]), 'to', Arr([m[0], m[1], clamp(az, ZMIN, ZMAX)]), 'hop', Max(0, Log2F(Max(d / 3, 1)))]);
end;

procedure TWorldMap.step(t: Float);
begin
  var a := anim;
  if IsNullish(a.t0) then a.t0 := t;
  var k := clamp((t - JNum(a.t0)) / JNum(a.ms), 0, 1);
  var e: Float;
  if k < 0.5 then e := 4 * k * k * k else e := 1 - Pow(-2 * k + 2, 3) / 2;
  var fr := a.from; var tt := a.to;
  cx := JNum(fr[0]) + (JNum(tt[0]) - JNum(fr[0])) * e;
  cy := JNum(fr[1]) + (JNum(tt[1]) - JNum(fr[1])) * e;
  z := JNum(fr[2]) + (JNum(tt[2]) - JNum(fr[2])) * e - JNum(a.hop) * Sin(PI * e) * 0.6;
  z := clamp(z, ZMIN, ZMAX);
  if k >= 1 then anim := JNull;
  invalidate;
end;

// ---------------------------------------------------------------- screen <-> map
function TWorldMap.size: TFloatArray;
begin
  result := [JNum(cv.clientWidth), JNum(cv.clientHeight)];
end;

function TWorldMap.scale: Float;
begin
  result := TILE * Pow(2, z);
end;

function TWorldMap.toScreen(x, y: Float): TFloatArray;
begin
  var sz := size;
  var s := scale;
  // wrap around the date line to the copy nearest the centre
  var dx := x - cx;
  dx := dx - MathRound(dx);
  result := [sz[0] / 2 + dx * s, sz[1] / 2 + (y - cy) * s];
end;

function TWorldMap.toMap(px, py: Float): TFloatArray;
begin
  var sz := size;
  var s := scale;
  result := [cx + (px - sz[0] / 2) / s, cy + (py - sz[1] / 2) / s];
end;

procedure TWorldMap.zoomAt(px, py, dz: Float);
begin
  var m := toMap(px, py);
  z := clamp(z + dz, ZMIN, ZMAX);
  var nm := toMap(px, py);
  cx := cx + RT(m[0] - nm[0]);
  cy := cy + RT(m[1] - nm[1]);
  fix;
end;

procedure TWorldMap.fix;
begin
  cx := FMod(FMod(cx, 1) + 1, 1);
  var h := size[1];
  var half := h / 2 / scale;
  if half >= 0.5 then cy := 0.5 else cy := clamp(cy, half, 1 - half);
  invalidate;
end;

// ---------------------------------------------------------------- input
procedure TWorldMap.bind;
var
  me: TWorldMap;
  c, ptrs, drag, pinch: Variant;
  moved: Float;
begin
  me := Self;
  c := cv;
  ptrs := NewMap;
  drag := JNull;
  pinch := JNull;
  moved := 0;
  c.addEventListener('pointerdown', procedure (e: Variant)
    begin
      c.setPointerCapture(e.pointerId);
      ptrs.set(e.pointerId, Arr([e.offsetX, e.offsetY]));
      me.anim := JNull;
      moved := 0;
      if JNum(ptrs.size) = 1 then drag := O(['x', e.offsetX, 'y', e.offsetY, 'heading', me.onArrow(JNum(e.offsetX), JNum(e.offsetY))]);
      if JNum(ptrs.size) = 2 then
      begin
        var vs: Variant;
        asm @vs = [...(@ptrs).values()]; end;
        var a := vs[0]; var b := vs[1];
        pinch := O(['d', Hypot2(JNum(a[0]) - JNum(b[0]), JNum(a[1]) - JNum(b[1])), 'z', me.z]);
        drag := JNull;
      end;
    end);
  c.addEventListener('pointermove', procedure (e: Variant)
    begin
      if not Truthy(ptrs.has(e.pointerId)) then
      begin
        me.hoverAt(JNum(e.offsetX), JNum(e.offsetY));
        exit;
      end;
      ptrs.set(e.pointerId, Arr([e.offsetX, e.offsetY]));
      if Truthy(pinch) and (JNum(ptrs.size) = 2) then
      begin
        var vs: Variant;
        asm @vs = [...(@ptrs).values()]; end;
        var a := vs[0]; var b := vs[1];
        var d := Hypot2(JNum(a[0]) - JNum(b[0]), JNum(a[1]) - JNum(b[1]));
        var target := JNum(pinch.z) + Log2F(d / Max(JNum(pinch.d), 1));
        me.zoomAt((JNum(a[0]) + JNum(b[0])) / 2, (JNum(a[1]) + JNum(b[1])) / 2, target - me.z);
        moved := 99;
        exit;
      end;
      if not Truthy(drag) then exit;
      var dx := JNum(e.offsetX) - JNum(drag.x); var dy := JNum(e.offsetY) - JNum(drag.y);
      moved := moved + RT(Abs(dx) + Abs(dy));
      if Truthy(drag.heading) and Truthy(me.point) then
      begin
        // turning the start's heading arrow
        var m := toMerc(JNum(me.point.lat), JNum(me.point.lon));
        var ps := me.toScreen(m[0], m[1]);
        var hd := FMod(deg(ArcTan2(JNum(e.offsetX) - ps[0], -(JNum(e.offsetY) - ps[1]))) + 360, 360);
        var np := ObjAssign(NewObj, me.point);
        np.heading := MathRound(hd);
        me.point := np;
        if Truthy(me.opts.onHeading) then CallFn(me.opts.onHeading, me.point.heading);
        me.invalidate;
        exit;
      end;
      var s := me.scale;
      me.cx := me.cx - dx / s;
      me.cy := me.cy - dy / s;
      drag.x := e.offsetX;
      drag.y := e.offsetY;
      c.style.cursor := 'grabbing';
      me.fix;
    end);
  var up := procedure (e: Variant)
    begin
      if not Truthy(ptrs.has(e.pointerId)) then exit;
      ptrs.delete(e.pointerId);
      c.style.cursor := '';
      if JNum(ptrs.size) < 2 then pinch := JNull;
      if Truthy(drag) and (moved < 5) and not Truthy(drag.heading) then me.clickAt(JNum(e.offsetX), JNum(e.offsetY));
      if JNum(ptrs.size) = 0 then drag := JNull;
    end;
  var upv: Variant;
  asm @upv = @up; end;
  c.addEventListener('pointerup', upv);
  c.addEventListener('pointercancel', upv);
  c.addEventListener('pointerleave', procedure
    begin
      if Truthy(me.hover) then
      begin
        me.hover := JNull;
        me.invalidate;
      end;
    end);
  c.addEventListener('wheel', procedure (e: Variant)
    begin
      e.preventDefault();
      me.anim := JNull;
      var k := 0.0022;
      if JNum(e.deltaMode) = 1 then k := 0.05;
      var dz := -JNum(e.deltaY) * k;
      me.zoomAt(JNum(e.offsetX), JNum(e.offsetY), clamp(dz, -1, 1));
    end, O(['passive', false]));
  c.addEventListener('dblclick', procedure (e: Variant)
    begin
      me.zoomAt(JNum(e.offsetX), JNum(e.offsetY), 1);
    end);
end;

function TWorldMap.onArrow(px, py: Float): Boolean;
begin
  if not Truthy(point) then exit(false);
  var m := toMerc(JNum(point.lat), JNum(point.lon));
  var s := toScreen(m[0], m[1]);
  var h := rad(JNum(point.heading));
  var tx := s[0] + Sin(h) * 46; var ty := s[1] - Cos(h) * 46;
  result := Hypot2(px - tx, py - ty) < 16;
end;

function TWorldMap.minKind: Integer;
begin
  if z < 4.5 then result := 2 else if z < 7 then result := 1 else result := 0;
end;

function TWorldMap.airportAt(px, py: Float; r: Float = 10): Variant;
begin
  var mk := minKind;
  result := JNull;
  var bd := r * r;
  for var i := 0 to ArrLen(apts) - 1 do
  begin
    var p := apts[i];
    if JNum(p.a.kind) < mk then continue;
    var s := toScreen(JNum(p.x), JNum(p.y));
    var d := Pow(s[0] - px, 2) + Pow(s[1] - py, 2);
    if d <= bd then
    begin
      bd := d;
      result := p.a;
    end;
  end;
end;

procedure TWorldMap.hoverAt(px, py: Float);
begin
  var a := airportAt(px, py);
  if Truthy(a) then cv.style.cursor := 'pointer'
  else if onArrow(px, py) then cv.style.cursor := 'grab'
  else cv.style.cursor := 'crosshair';
  if not SameValue(a, hover) then
  begin
    hover := a;
    hoverPx := Arr([px, py]);
    invalidate;
  end;
end;

procedure TWorldMap.clickAt(px, py: Float);
begin
  if (not Truthy(opts.onAirport)) and (not Truthy(opts.onPoint)) then exit;
  var a := airportAt(px, py);
  if Truthy(a) then
  begin
    select(a, false);
    if Truthy(opts.onAirport) then CallFn(opts.onAirport, a);
    exit;
  end;
  var m := toMap(px, py);
  var ll := fromMerc(FMod(FMod(m[0], 1) + 1, 1), clamp(m[1], 0, 1));
  var hd: Variant := 0;
  if Truthy(point) then hd := Coalesce(point.heading, 0);
  setPoint(O(['lat', ll[0], 'lon', ll[1], 'heading', hd]));
  if Truthy(opts.onPoint) then CallFn(opts.onPoint, ll[0], ll[1]);
end;

// ---------------------------------------------------------------- drawing
procedure TWorldMap.draw;
begin
  dirty := false;
  var c := cv; var g := ctx;
  var dpr := Min(JNum(OrElse(JWin.devicePixelRatio, 1)), 2);
  var sz := size;
  var w := sz[0]; var h := sz[1];
  if (w = 0) or (h = 0) then exit;
  if (JNum(c.width) <> MathRound(w * dpr)) or (JNum(c.height) <> MathRound(h * dpr)) then
  begin
    c.width := MathRound(w * dpr);
    c.height := MathRound(h * dpr);
    fix;
  end;
  g.setTransform(dpr, 0, 0, dpr, 0, 0);
  g.fillStyle := '#0b1724';
  g.fillRect(0, 0, w, h);
  // imagery a level finer on sharp screens; labels at the zoom itself
  var extra: Float := 0;
  if dpr > 1.3 then extra := 0.4;
  var zi := Round(clamp(MathRound(z + extra), 1, 18));
  img.&begin;
  lab.&begin;
  layer(img, zi, 1);
  if labels then layer(lab, Round(clamp(MathRound(z), 1, 13)), 0.95);
  img.prune;
  lab.prune;
  night(w, h);
  airports(w, h);
  marks;
  // attribution
  g.font := '10px system-ui, sans-serif';
  g.textAlign := 'right';
  g.textBaseline := 'bottom';
  g.fillStyle := 'rgba(0,0,0,0.5)';
  var at := 'Esri, Maxar, Earthstar Geographics · OurAirports';
  var tw := JNum(g.measureText(at).width);
  g.fillRect(w - tw - 10, h - 15, tw + 10, 15);
  g.fillStyle := '#cfd8e3';
  g.fillText(at, w - 5, h - 2);
end;

procedure TWorldMap.layer(tiles: TTiles; tz: Integer; alpha: Float);
begin
  var g := ctx;
  var n := Round(Pow(2, tz));
  var s := scale / n; // tile size on screen
  var sz := size;
  var w := sz[0]; var h := sz[1];
  var m0 := toMap(0, 0);
  var x0 := m0[0]; var y0 := m0[1];
  var tx0 := Floor(x0 * n); var ty0 := Max(0, Floor(y0 * n));
  var tx1 := Floor((x0 + w / scale) * n); var ty1 := Min(n - 1, Floor((y0 + h / scale) * n));
  g.globalAlpha := alpha;
  g.imageSmoothingQuality := 'high';
  for var ty := ty0 to ty1 do
    for var tx := tx0 to tx1 do
    begin
      var wx := ((tx mod n) + n) mod n;
      var sx := (tx / n - x0) * scale; var sy := (ty / n - y0) * scale;
      var im := tiles.get(tz, wx, ty);
      if Truthy(im) then
      begin
        g.drawImage(im, sx, sy, s + 0.5, s + 0.5);
        continue;
      end;
      // a parent tile already here stands in, cut to this quarter
      var up := 1;
      while (up <= 6) and (tz - up >= 0) do
      begin
        var k := Round(Pow(2, up));
        var p := tiles.peek(tz - up, Floor(wx / k), Floor(ty / k));
        if Truthy(p) then
        begin
          var sb := TILE / k;
          g.drawImage(p, (wx mod k) * sb, (ty mod k) * sb, sb, sb, sx, sy, s + 0.5, s + 0.5);
          break;
        end;
        up := up + 1;
      end;
    end;
  g.globalAlpha := 1;
end;

procedure TWorldMap.night(w, h: Float);
begin
  if not Truthy(opts.sun) then exit;
  var sun := CallFn(opts.sun);
  if not Truthy(sun) then exit;
  var g := ctx;
  var sl := rad(JNum(sun[0])); var so := rad(JNum(sun[1]));
  var sx := Cos(sl) * Cos(so); var sy := Cos(sl) * Sin(so); var sz := Sin(sl);
  var stp := 12;
  var py: Float := 0;
  while py < h do
  begin
    var my := toMap(0, py + stp / 2)[1];
    if (my < 0) or (my > 1) then
    begin
      py := py + stp;
      continue;
    end;
    var lat := rad(fromMerc(0, my)[0]);
    var cl := Cos(lat); var slat := Sin(lat);
    var px: Float := 0;
    while px < w do
    begin
      var mx := toMap(px + stp / 2, 0)[0];
      var lon := mx * 2 * PI - PI;
      var c := cl * Cos(lon) * sx + cl * Sin(lon) * sy + slat * sz;
      var a := clamp((0.1 - c) / 0.2, 0, 1) * 0.5;
      if a >= 0.01 then
      begin
        g.fillStyle := 'rgba(4,8,24,' + Fixed(a, 3) + ')';
        g.fillRect(px, py, stp, stp);
      end;
      px := px + stp;
    end;
    py := py + stp;
  end;
end;

procedure TWorldMap.airports(w, h: Float);
begin
  var g := ctx;
  var mk := minKind;
  var big := z >= 9;
  var pad := 20;
  var labelled := 0;
  for var i := 0 to ArrLen(apts) - 1 do
  begin
    var p := apts[i];
    var a := p.a;
    var kind := JNum(a.kind);
    if kind < mk then continue;
    var s := toScreen(JNum(p.x), JNum(p.y));
    var x := s[0]; var y := s[1];
    if (x < -pad) or (y < -pad) or (x > w + pad) or (y > h + pad) then continue;
    var r: Float;
    if kind = 2 then r := 4.5 else if kind = 1 then r := 3.5 else r := 2.6;
    if big then r := r * 1.3 else r := r * 1;
    var paved := false;
    for var j := 0 to ArrLen(a.rwys) - 1 do if Truthy(a.rwys[j].paved) then paved := true;
    g.beginPath();
    g.arc(x, y, r, 0, 2 * PI);
    if kind = 2 then g.fillStyle := '#4fa8ff'
    else if kind = 1 then g.fillStyle := '#9fd0ff'
    else if paved then g.fillStyle := '#e8eef5'
    else g.fillStyle := '#8fd18b';
    g.fill();
    g.lineWidth := 1.2;
    g.strokeStyle := 'rgba(5,12,24,0.85)';
    g.stroke();
    // runways as lines when zoomed in
    if z >= 11 then
    begin
      g.strokeStyle := 'rgba(255,255,255,0.85)';
      g.lineWidth := Max(1.5, (scale / 4e7) * 45);
      for var j := 0 to ArrLen(a.rwys) - 1 do
      begin
        var q := a.rwys[j];
        if (not Truthy(q.pos[0])) or (not Truthy(q.pos[1])) then continue;
        var ma := toMerc(JNum(q.pos[0][0]), JNum(q.pos[0][1]));
        var sa := toScreen(ma[0], ma[1]);
        var mb := toMerc(JNum(q.pos[1][0]), JNum(q.pos[1][1]));
        var sb := toScreen(mb[0], mb[1]);
        g.beginPath();
        g.moveTo(sa[0], sa[1]);
        g.lineTo(sb[0], sb[1]);
        g.stroke();
      end;
    end;
    // names of the bigger ones when there is room
    var show := ((kind = 2) and (z >= 5)) or ((kind = 1) and (z >= 8)) or (z >= 10.5);
    if show and (labelled < 160) then
    begin
      labelled := labelled + 1;
      tag(JStr(a.ident), x + r + 4, y, 11, 'rgba(8,14,24,0.6)');
    end;
  end;
end;

procedure TWorldMap.drawRoute;
begin
  var g := ctx;
  var pts := NewArr;
  for var i := 0 to ArrLen(route) - 1 do
  begin
    var p := ObjAssign(NewObj, route[i]);
    var m := toMerc(JNum(p.lat), JNum(p.lon));
    var s := toScreen(m[0], m[1]);
    p.s := Arr([s[0], s[1]]);
    pts.push(p);
  end;
  g.save();
  g.lineWidth := 3;
  g.strokeStyle := 'rgba(0,0,0,0.5)';
  g.beginPath();
  for var i := 0 to ArrLen(pts) - 1 do
    if i > 0 then g.lineTo(pts[i].s[0], pts[i].s[1]) else g.moveTo(pts[i].s[0], pts[i].s[1]);
  g.stroke();
  g.setLineDash(Arr([8, 6]));
  g.lineWidth := 2;
  g.strokeStyle := '#ffd25a';
  g.stroke();
  g.setLineDash(NewArr);
  var mpp := 1 / RT(scale / (2 * PI * 6371008.8)); // metres per pixel at the equator
  var n := 0;
  for var i := 0 to ArrLen(pts) - 1 do
  begin
    var p := pts[i];
    var x := JNum(p.s[0]); var y := JNum(p.s[1]);
    // the radius a waypoint counts within, when it is big enough to see
    if Truthy(p.r) then
    begin
      var rp := JNum(p.r) / (mpp * Cos(rad(JNum(p.lat))));
      if rp > 6 then
      begin
        g.beginPath();
        g.arc(x, y, rp, 0, 2 * PI);
        g.fillStyle := 'rgba(255,210,90,0.12)';
        g.fill();
        g.strokeStyle := 'rgba(255,210,90,0.6)';
        g.lineWidth := 1;
        g.stroke();
      end;
    end;
    var kind := JStr(p.kind);
    var col, lbl: String;
    if kind = 'start' then col := '#37b85a' else if kind = 'goal' then col := '#e2534a' else col := '#ffd25a';
    if kind = 'start' then lbl := 'S'
    else if kind = 'goal' then lbl := 'Z'
    else
    begin
      n := n + 1;
      lbl := IntToStr(n);
    end;
    g.beginPath();
    g.arc(x, y, 10, 0, 2 * PI);
    g.fillStyle := col;
    g.fill();
    g.lineWidth := 2;
    g.strokeStyle := '#0b1220';
    g.stroke();
    if kind = 'wp' then g.fillStyle := '#111' else g.fillStyle := '#fff';
    g.font := '700 11px system-ui, sans-serif';
    g.textAlign := 'center';
    g.textBaseline := 'middle';
    g.fillText(lbl, x, y + 0.5);
    if Truthy(p.name) then tag(JStr(p.name), x + 14, y, 11, 'rgba(8,14,24,0.7)');
  end;
  g.restore();
end;

procedure TWorldMap.tag(const text: String; x, y, sz: Float; const bg: String);
begin
  var g := ctx;
  g.font := '600 ' + JStr(sz) + 'px system-ui, sans-serif';
  g.textAlign := 'left';
  g.textBaseline := 'middle';
  var tw := JNum(g.measureText(text).width);
  g.fillStyle := bg;
  g.fillRect(x - 3, y - sz * 0.75, tw + 6, sz * 1.5);
  g.fillStyle := '#fff';
  g.fillText(text, x, y);
end;

procedure TWorldMap.marks;
begin
  var g := ctx;
  if Truthy(route) then drawRoute;
  if Truthy(sel) then
  begin
    var m := toMerc(JNum(sel.lat), JNum(sel.lon));
    var s := toScreen(m[0], m[1]);
    g.beginPath();
    g.arc(s[0], s[1], 11, 0, 2 * PI);
    g.lineWidth := 2.5;
    g.strokeStyle := '#ffd25a';
    g.stroke();
  end;
  if Truthy(point) then
  begin
    var m := toMerc(JNum(point.lat), JNum(point.lon));
    var s := toScreen(m[0], m[1]);
    var x := s[0]; var y := s[1];
    var hd := rad(JNum(point.heading));
    g.strokeStyle := '#ffd25a';
    g.lineWidth := 2;
    g.beginPath();
    g.moveTo(x - 14, y); g.lineTo(x - 5, y);
    g.moveTo(x + 5, y); g.lineTo(x + 14, y);
    g.moveTo(x, y - 14); g.lineTo(x, y - 5);
    g.moveTo(x, y + 5); g.lineTo(x, y + 14);
    g.stroke();
    // the heading arrow (drag its tip to turn it)
    var tx := x + Sin(hd) * 46; var ty := y - Cos(hd) * 46;
    g.beginPath();
    g.moveTo(x + Sin(hd) * 16, y - Cos(hd) * 16);
    g.lineTo(tx, ty);
    g.stroke();
    g.beginPath();
    g.moveTo(tx + Sin(hd) * 4, ty - Cos(hd) * 4);
    g.lineTo(tx - Sin(hd - 0.5) * 12, ty + Cos(hd - 0.5) * 12);
    g.lineTo(tx - Sin(hd + 0.5) * 12, ty + Cos(hd + 0.5) * 12);
    g.closePath();
    g.fillStyle := '#ffd25a';
    g.fill();
  end;
  if Truthy(hover) then
  begin
    var a := hover;
    var m := toMerc(JNum(a.lat), JNum(a.lon));
    var s := toScreen(m[0], m[1]);
    var x := s[0]; var y := s[1];
    var n := ArrLen(a.rwys);
    var longest: Float;
    asm @longest = Math.max(0, ...(@a).rwys.map((q) => q.len)); end;
    var line2 := '';
    if Truthy(a.city) then line2 := JStr(a.city) + ', ';
    line2 := line2 + JStr(a.country) + ' · ' + IntToStr(n) + ' Bahn';
    if n <> 1 then line2 := line2 + 'en';
    if (longest <> 0) and not IsNaNJS(longest) then line2 := line2 + ', ' + JStr(MathRound(longest)) + ' m';
    var ctx2 := ctx;
    ctx2.font := '600 13px system-ui, sans-serif';
    var l1 := JStr(a.ident) + '  ' + JStr(a.name);
    var w1 := JNum(ctx2.measureText(l1).width);
    ctx2.font := '12px system-ui, sans-serif';
    var w2 := JNum(ctx2.measureText(line2).width);
    var bw := Max(w1, w2) + 16; var bh := 40;
    var cw := size[0];
    var bx := Min(x + 12, cw - bw - 4); var by := Max(y - bh - 10, 4);
    ctx2.fillStyle := 'rgba(14,20,30,0.92)';
    ctx2.strokeStyle := 'rgba(255,255,255,0.15)';
    ctx2.lineWidth := 1;
    ctx2.beginPath();
    if Truthy(ctx2.roundRect) then ctx2.roundRect(bx, by, bw, bh, 6);
    ctx2.fill();
    ctx2.stroke();
    ctx2.fillStyle := '#fff';
    ctx2.textAlign := 'left';
    ctx2.textBaseline := 'top';
    ctx2.font := '600 13px system-ui, sans-serif';
    ctx2.fillText(l1, bx + 8, by + 6);
    ctx2.font := '12px system-ui, sans-serif';
    ctx2.fillStyle := '#b9c4d2';
    ctx2.fillText(line2, bx + 8, by + 23);
  end;
end;

end.
