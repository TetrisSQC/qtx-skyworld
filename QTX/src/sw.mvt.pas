unit sw.mvt;

// 1:1 port of NativeJS/src/mvt.js
// Minimal Mapbox Vector Tile reader (port of src/mvt.rs) plus the vector
// tile half of src/sources.rs: the OpenFreeMap endpoint, and `vector()`,
// which turns the decoded layers into the VecTile the detail builder uses
// (water, buildings, roads, land cover / use, airfield pavement).
// Decoded data stays plain JS (Variant) because it crosses worker boundaries.

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  // Road classes.
  RC_MOTORWAY = 0; RC_TRUNK = 1; RC_PRIMARY = 2; RC_SECONDARY = 3; RC_TERTIARY = 4;
  RC_MINOR = 5; RC_SERVICE = 6; RC_TRACK = 7; RC_PATH = 8; RC_RAIL = 9;
  // Land cover kinds.
  LC_WOOD = 1; LC_SCRUB = 2; LC_GRASS = 3; LC_FARM = 4; LC_WET = 5; LC_BARE = 6; LC_ROCK = 7;
  // Land use kinds.
  LU_RESIDENTIAL = 1; LU_COMMERCIAL = 2; LU_INDUSTRIAL = 3; LU_OPEN = 4;
  // Airfield polygon kinds.
  AP_APRON = 1; AP_RUNWAY = 2; AP_TAXIWAY = 3; AP_HELIPAD = 4; AP_GROUNDS = 5;

// Signed area of a ring of [x, y] (positive = counter-clockwise in y-up).
function signedArea(r: Variant): Float;
// gunzip if the buffer is gzip-compressed (Promise of Uint8Array; DecompressionStream).
function maybeGunzip(data: Variant): Variant;
// Decode the requested layers of an (uncompressed) vector tile.
// Returns {name: {extent, features: [{kind (1 point, 2 line, 3 polygon), rings: [[[x,y]...]], props}]}}
function decode(data, want: Variant): Variant;
// Even-odd scanline fill of rings (in pixel coordinates) into a w x h 8-bit raster.
// mode 'max': pixel = max(pixel, value); 'set': pixel = value.
procedure fillRings(buf: Variant; w, h: Integer; rings: Variant; value: Integer; mode: String = 'max');
// Rasterise polygons in tile units (0..ext) into a w x w grid.
procedure raster(buf: Variant; w: Integer; ext: Float; rings: Variant; value: Integer; mode: String = 'max');
// raster() under another name, for units with a RASTER constant (sw.detail.*)
procedure mvtRaster(buf: Variant; w: Integer; ext: Float; rings: Variant; value: Integer; mode: String = 'max');
// Pixels within hw (pixels) of a polyline (tile units scaled by k) -> hit(index).
procedure thickLine(pts: Variant; k, hw: Float; n: Integer; hit: procedure(i: Integer));
// CSS-ish colour as tagged on OSM buildings: #rgb, #rrggbb or a common name ([r,g,b] or null).
function parseColour(s: Variant): Variant;
function VEC_LAYERS: Variant;
// The parts of a decoded vector tile the detail builder uses (sources.rs `vector`).
function vector(layers: Variant): Variant;
// Tile URL template of the current OpenFreeMap planet build (Promise of string).
function vecTemplate: Variant; overload;
function vecTemplate(fetchFn: Variant): Variant; overload;
// Fetch and decode one vector tile into a VecTile (Promise).
function fetchVector(z, x, y: Integer): Variant; overload;
function fetchVector(z, x, y: Integer; fetchFn: Variant): Variant; overload;

implementation

//#############################################################################
// protobuf
//#############################################################################

type
  TRange = record
    s, e: Integer;
  end;

  TPb = class
  public
    b: Variant;
    p, &end: Integer;
    constructor Create(ab: Variant); overload;
    constructor Create(ab: Variant; ap, aend: Integer); overload;
    function done: Boolean;
    function varint: Float;
    function bytes: TRange;
    procedure skip(wire: Integer);
  end;

constructor TPb.Create(ab: Variant);
begin
  b := ab;
  p := 0;
  &end := ab.length;
end;

constructor TPb.Create(ab: Variant; ap, aend: Integer);
begin
  b := ab;
  p := ap;
  &end := aend;
end;

function TPb.done: Boolean;
begin
  result := p >= &end;
end;

function TPb.varint: Float;
begin
  // up to 2^53 exactly; protobuf values here never need more
  var v: Float := 0;
  var mul: Float := 1;
  while p < &end do
  begin
    var c: Integer := b[p];
    Inc(p);
    v := v + (c and $7f) * mul;
    if ((c and $80) = 0) or (mul > 72057594037927936.0) then break;
    mul := mul * 128;
  end;
  result := v;
end;

// [start, end) of a length-delimited field
function TPb.bytes: TRange;
begin
  var n := Round(varint);
  result.s := p;
  result.e := Min(p + n, &end);
  p := result.e;
end;

procedure TPb.skip(wire: Integer);
begin
  case wire of
    0: varint;
    1: p := p + 8;
    2: bytes;
    5: p := p + 4;
  else
    p := &end;
  end;
end;

var
  td: Variant;
  template: Variant;
  FNamed: Variant;

function str(b: Variant; r: TRange): String;
begin
  if IsUndef(td) then asm @td = new TextDecoder(); end;
  result := td.decode(b.subarray(r.s, r.e));
end;

// low 3 bits / shift of a protobuf key (keys fit in 32 bits)
function wireOf(key: Float): Integer;
begin
  result := Round(key) and 7;
end;

function fieldOf(key: Float): Integer;
begin
  result := Sar32(Round(key), 3);
end;

function signedArea(r: Variant): Float;
begin
  var a: Float := 0;
  var n := ArrLen(r);
  for var i := 0 to n - 1 do
  begin
    var p := r[i]; var q := r[(i + 1) mod n];
    a := a + Float(p[0]) * Float(q[1]) - Float(q[0]) * Float(p[1]);
  end;
  result := a * 0.5;
end;

function maybeGunzip(data: Variant): Variant;
begin
  if (ArrLen(data) > 2) and (data[0] = $1f) and (data[1] = $8b) then
  begin
    var ds, blob: Variant;
    asm
      @ds = new DecompressionStream('gzip');
      @blob = new Blob([@data]);
      @result = new Response((@blob).stream().pipeThrough(@ds)).arrayBuffer().then((out) => new Uint8Array(out));
    end;
  end else
    result := Resolved(data);
end;

function decodeValue(b: Variant; r: TRange): Variant;
begin
  var pb := TPb.Create(b, r.s, r.e);
  var v: Variant := true; // a bool (kept as true)
  while not pb.done do
  begin
    var key := pb.varint;
    var f := fieldOf(key); var w := wireOf(key);
    if (f = 1) and (w = 2) then v := str(b, pb.bytes)
    else if (f = 2) and (w = 5) then
    begin
      var off: Integer := b.byteOffset + pb.p;
      v := NewDataView(b.buffer).getFloat32(off, true);
      pb.p := pb.p + 4;
    end else if (f = 3) and (w = 1) then
    begin
      var off: Integer := b.byteOffset + pb.p;
      v := NewDataView(b.buffer).getFloat64(off, true);
      pb.p := pb.p + 8;
    end else if ((f = 4) or (f = 5)) and (w = 0) then
    begin
      var n := pb.varint;
      // int64 as two's complement varint: negative numbers come out >= 2^63
      if n >= Pow(2, 63) then v := n - Pow(2, 64) else v := n;
    end else if (f = 6) and (w = 0) then
    begin
      var n := pb.varint;
      if FMod(n, 2) = 1 then v := -(n + 1) / 2 else v := n / 2;
    end else if (f = 7) and (w = 0) then
    begin
      pb.varint;
      v := true;
    end else
      pb.skip(w);
  end;
  result := v;
end;

function zz(n: Integer): Integer;
begin
  result := ToI32(Shr32(n, 1) xor -(n and 1));
end;

function decodeFeature(b: Variant; r: TRange; keys, vals: Variant): Variant;
begin
  var pb := TPb.Create(b, r.s, r.e);
  var kind := 0;
  var tags: array of Integer;
  var geom: array of Integer;
  var hasGeom := false;
  while not pb.done do
  begin
    var key := pb.varint;
    var f := fieldOf(key); var w := wireOf(key);
    if (f = 2) and (w = 2) then
    begin
      var tr := pb.bytes;
      var p := TPb.Create(b, tr.s, tr.e);
      while not p.done do tags.Add(Round(p.varint));
    end else if (f = 3) and (w = 0) then
      kind := Round(pb.varint)
    else if (f = 4) and (w = 2) then
    begin
      var gr := pb.bytes;
      var p := TPb.Create(b, gr.s, gr.e);
      geom.Clear;
      hasGeom := true;
      while not p.done do geom.Add(ToU32(p.varint));
    end else
      pb.skip(w);
  end;
  var props := NewObj;
  var i := 0;
  while i + 1 < tags.Length do
  begin
    var k := keys[tags[i]]; var v := vals[tags[i + 1]];
    if (not IsUndef(k)) and (not IsUndef(v)) then props[JStr(k)] := v;
    i := i + 2;
  end;
  var rings := NewArr;
  var cur := NewArr;
  var x := 0; var y := 0;
  i := 0;
  if hasGeom then
    while i < geom.Length do
    begin
      var cmd := geom[i] and 7; var count := Shr32(geom[i], 3);
      Inc(i);
      if (cmd = 1) or (cmd = 2) then
      begin
        for var k := 0 to count - 1 do
        begin
          if i + 1 >= geom.Length then break;
          if (cmd = 1) and (ArrLen(cur) > 0) then
          begin
            rings.push(cur);
            cur := NewArr;
          end;
          x := x + zz(geom[i]);
          y := y + zz(geom[i + 1]);
          i := i + 2;
          var pt: array of Integer := [x, y];
          cur.push(pt);
        end;
      end else if cmd = 7 then
      begin
        if ArrLen(cur) > 0 then
        begin
          rings.push(cur);
          cur := NewArr;
        end;
      end else
        break;
    end;
  if ArrLen(cur) > 0 then rings.push(cur);
  result := NewObj;
  result.kind := kind;
  result.rings := rings;
  result.props := props;
end;

function decodeLayer(b: Variant; s, e: Integer; want: Variant): Variant;
begin
  // name first, so unwanted layers cost nothing
  var pb := TPb.Create(b, s, e);
  var name := '';
  while not pb.done do
  begin
    var key := pb.varint;
    if (fieldOf(key) = 1) and (wireOf(key) = 2) then
    begin
      name := str(b, pb.bytes);
      break;
    end;
    pb.skip(wireOf(key));
  end;
  if not Truthy(want.includes(name)) then exit(JNull);
  pb := TPb.Create(b, s, e);
  var keys := NewArr; var vals := NewArr;
  var feats: array of TRange;
  var extent: Float := 4096;
  while not pb.done do
  begin
    var key := pb.varint;
    var f := fieldOf(key); var w := wireOf(key);
    if (f = 2) and (w = 2) then feats.Add(pb.bytes)
    else if (f = 3) and (w = 2) then keys.push(str(b, pb.bytes))
    else if (f = 4) and (w = 2) then vals.push(decodeValue(b, pb.bytes))
    else if (f = 5) and (w = 0) then extent := pb.varint
    else pb.skip(w);
  end;
  var features := NewArr;
  for var fr in feats do features.push(decodeFeature(b, fr, keys, vals));
  var layer := NewObj;
  layer.extent := extent;
  layer.features := features;
  result := [Variant(name), layer];
end;

function decode(data, want: Variant): Variant;
begin
  var out := NewObj;
  var pb := TPb.Create(data);
  while not pb.done do
  begin
    var key := pb.varint;
    if (Floor(key / 8) = 3) and (wireOf(key) = 2) then
    begin
      var r := pb.bytes;
      var l := decodeLayer(data, r.s, r.e, want);
      if Truthy(l) then out[JStr(l[0])] := l[1];
    end else
      pb.skip(wireOf(key));
  end;
  result := out;
end;

//#############################################################################
// rasters
//#############################################################################

procedure fillRings(buf: Variant; w, h: Integer; rings: Variant; value: Integer; mode: String = 'max');
begin
  var rows := NewMap;
  for var ri := 0 to ArrLen(rings) - 1 do
  begin
    var r := rings[ri];
    var n := ArrLen(r);
    if n < 3 then continue;
    for var i := 0 to n - 1 do
    begin
      var a := r[i]; var b := r[(i + 1) mod n];
      var ay: Float := a[1]; var by: Float := b[1];
      if ay = by then continue;
      if ay > by then
      begin
        var t := a; a := b; b := t;
        ay := a[1]; by := b[1];
      end;
      var ax: Float := a[0]; var bx: Float := b[0];
      var y0 := Max(Ceil(ay - 0.5), 0);
      var y1 := Min(Ceil(by - 0.5), h);
      var slope := (bx - ax) / (by - ay);
      for var y := y0 to y1 - 1 do
      begin
        var xs := rows.get(y);
        if not Truthy(xs) then
        begin
          xs := NewArr;
          rows.set(y, xs);
        end;
        xs.push(ax + (y + 0.5 - ay) * slope);
      end;
    end;
  end;
  rows.forEach(procedure (xs, y: Variant)
  begin
    var xa := TFloatArray(xs);
    if xa.Length < 2 then exit;
    xa.Sort(function (p, q: Float): Integer begin result := Sign(p - q); end);
    var k := 0;
    var o: Integer := y * w;
    while k + 1 < xa.Length do
    begin
      var x0 := Max(Ceil(xa[k] - 0.5), 0);
      var x1 := Min(Ceil(xa[k + 1] - 0.5), w);
      if mode = 'set' then
        for var x := x0 to x1 - 1 do buf[o + x] := value
      else
        for var x := x0 to x1 - 1 do
          if buf[o + x] < value then buf[o + x] := value;
      k := k + 2;
    end;
  end);
end;

function scaleRings(rings: Variant; k: Float): Variant;
begin
  result := NewArr;
  for var i := 0 to ArrLen(rings) - 1 do
  begin
    var r := rings[i];
    var o := NewArr;
    for var j := 0 to ArrLen(r) - 1 do
    begin
      var p: TFloatArray := [Float(r[j][0]) * k, Float(r[j][1]) * k];
      o.push(p);
    end;
    result.push(o);
  end;
end;

function scalePts(pts: Variant; k: Float): Variant;
begin
  result := NewArr;
  for var j := 0 to ArrLen(pts) - 1 do
  begin
    var p: TFloatArray := [Float(pts[j][0]) * k, Float(pts[j][1]) * k];
    result.push(p);
  end;
end;

procedure raster(buf: Variant; w: Integer; ext: Float; rings: Variant; value: Integer; mode: String = 'max');
begin
  var k := w / ext;
  fillRings(buf, w, w, scaleRings(rings, k), value, mode);
end;

procedure thickLine(pts: Variant; k, hw: Float; n: Integer; hit: procedure(i: Integer));
begin
  for var s := 0 to ArrLen(pts) - 2 do
  begin
    var a0 := Float(pts[s][0]) * k; var a1 := Float(pts[s][1]) * k;
    var b0 := Float(pts[s + 1][0]) * k; var b1 := Float(pts[s + 1][1]) * k;
    var x0 := Max(Floor(Min(a0, b0) - hw), 0); var x1 := Min(Ceil(Max(a0, b0) + hw), n);
    var y0 := Max(Floor(Min(a1, b1) - hw), 0); var y1 := Min(Ceil(Max(a1, b1) + hw), n);
    var d0 := b0 - a0; var d1 := b1 - a1;
    var dd := Max(d0 * d0 + d1 * d1, 1e-6);
    for var y := y0 to y1 - 1 do
      for var x := x0 to x1 - 1 do
      begin
        var px := x + 0.5 - a0; var py := y + 0.5 - a1;
        var t := Max(0, Min(1, (px * d0 + py * d1) / dd));
        var ex := px - d0 * t; var ey := py - d1 * t;
        if ex * ex + ey * ey < hw * hw then hit(y * n + x);
      end;
  end;
end;

//#############################################################################
// VecTile
//#############################################################################

function NAMED: Variant;
begin
  if IsUndef(FNamed) then
    asm
      @FNamed = {
        white: [240, 240, 236], black: [40, 40, 42], grey: [140, 140, 140], gray: [140, 140, 140],
        lightgrey: [196, 196, 196], lightgray: [196, 196, 196], silver: [196, 196, 196],
        darkgrey: [90, 90, 92], darkgray: [90, 90, 92], red: [170, 60, 50], maroon: [120, 45, 40], darkred: [120, 45, 40],
        brown: [125, 85, 60], orange: [215, 135, 70], yellow: [225, 200, 110], beige: [226, 214, 186], cream: [226, 214, 186],
        ivory: [226, 214, 186], tan: [200, 175, 135], sand: [200, 175, 135], pink: [225, 180, 180], green: [100, 140, 95],
        blue: [95, 130, 175], lightblue: [160, 195, 220],
      };
    end;
  result := FNamed;
end;

function parseColour(s: Variant): Variant;
begin
  if JTypeOf(s) <> 'string' then exit(JNull);
  var t := JStr(s.trim().toLowerCase());
  if Truthy(Variant(t).startsWith('#')) then
  begin
    var h: String := Variant(t).slice(1);
    var ok := h.Length > 0;
    for var ch in h do
      if not (((ch >= '0') and (ch <= '9')) or ((ch >= 'a') and (ch <= 'f'))) then ok := false;
    if not ok then exit(JNull);
    var v := ParseIntJS(h, 16);
    if h.Length = 6 then
    begin
      var c: array of Integer := [(v shr 16) and 255, (v shr 8) and 255, v and 255];
      exit(c);
    end;
    if h.Length = 3 then
    begin
      var c: array of Integer := [((v shr 8) and 15) * 17, ((v shr 4) and 15) * 17, (v and 15) * 17];
      exit(c);
    end;
    exit(JNull);
  end;
  result := OrElse(NAMED[t], JNull);
end;

// number, numeric string or null
function num(v: Variant): Variant;
begin
  asm @result = (typeof @v === 'number' ? @v : typeof @v === 'string' && (@v).trim() !== '' && !isNaN(+@v) ? +@v : null); end;
end;

// Split multipolygon rings: a ring wound like the first one starts a new polygon.
function splitPolys(rings: Variant; k: Float = 1): Variant;
begin
  var out := NewArr;
  if ArrLen(rings) = 0 then exit(out);
  var sign := MathSign(signedArea(rings[0]));
  var cur := NewArr;
  for var i := 0 to ArrLen(rings) - 1 do
  begin
    var r := rings[i];
    if ArrLen(r) < 3 then continue;
    if k <> 1 then r := scalePts(r, k);
    if (MathSign(signedArea(r)) = sign) and (ArrLen(cur) > 0) then
    begin
      out.push(cur);
      cur := NewArr;
    end;
    cur.push(r);
  end;
  if ArrLen(cur) > 0 then out.push(cur);
  result := out;
end;

function VEC_LAYERS: Variant;
begin
  var l: array of String := ['water', 'building', 'transportation', 'landcover', 'landuse', 'aeroway'];
  result := l;
end;

function strIn(const s: String; const list: array of String): Boolean;
begin
  result := list.IndexOf(s) >= 0;
end;

function vector(layers: Variant): Variant;
begin
  var vt := NewObj;
  vt.extent := 4096;
  vt.water := NewArr; vt.buildings := NewArr; vt.roads := NewArr; vt.landcover := NewArr;
  vt.landuse := NewArr; vt.aeroLines := NewArr; vt.aeroPolys := NewArr;
  var L := layers;
  if Truthy(L.water) then
  begin
    vt.extent := L.water.extent;
    var fs := L.water.features;
    for var i := 0 to ArrLen(fs) - 1 do
    begin
      var f := fs[i];
      if f.kind <> 3 then continue;
      var c := JStr(f.props['class']);
      var cls := 2;
      if c = 'ocean' then cls := 1 else if c = 'river' then cls := 3;
      vt.water.push([Variant(cls), f.rings]);
    end;
  end;
  if Truthy(L.building) then
  begin
    vt.extent := L.building.extent;
    var fs := L.building.features;
    for var i := 0 to ArrLen(fs) - 1 do
    begin
      var f := fs[i];
      if (f.kind <> 3) or (ArrLen(f.rings) = 0) then continue;
      if not IsUndef(f.props.hide_3d) then continue;
      var height := Coalesce(num(f.props.render_height), 6);
      var minHeight := Coalesce(num(f.props.render_min_height), 0);
      var colour := parseColour(f.props.colour);
      var polys := splitPolys(f.rings);
      for var j := 0 to ArrLen(polys) - 1 do
      begin
        var b := NewObj;
        b.rings := polys[j];
        b.height := height;
        b.minHeight := minHeight;
        b.colour := colour;
        vt.buildings.push(b);
      end;
    end;
  end;
  if Truthy(L.transportation) then
  begin
    var k := Float(vt.extent) / Float(L.transportation.extent);
    var fs := L.transportation.features;
    for var i := 0 to ArrLen(fs) - 1 do
    begin
      var f := fs[i];
      if f.kind <> 2 then continue;
      var sub := JStr(OrElse(f.props.subclass, ''));
      var cls: Integer;
      var c := JStr(f.props['class']);
      if c = 'motorway' then cls := RC_MOTORWAY
      else if c = 'trunk' then cls := RC_TRUNK
      else if c = 'primary' then cls := RC_PRIMARY
      else if c = 'secondary' then cls := RC_SECONDARY
      else if c = 'tertiary' then cls := RC_TERTIARY
      else if (c = 'minor') or (c = 'raceway') then cls := RC_MINOR
      else if (c = 'service') or (c = 'busway') then cls := RC_SERVICE
      else if c = 'track' then cls := RC_TRACK
      else if c = 'path' then
      begin
        if (sub = 'platform') or (sub = 'corridor') or (sub = 'steps') then continue;
        cls := RC_PATH;
      end
      else if c = 'rail' then cls := RC_RAIL
      else continue;
      var brunnel := 0;
      if JStr(f.props.brunnel) = 'bridge' then brunnel := 1
      else if JStr(f.props.brunnel) = 'tunnel' then brunnel := 2;
      var layer := Coalesce(num(f.props.layer), 0);
      // (roads: one-way (reversed where drawn against the traffic), slip roads, alleys / pedestrian streets)
      var ow: Float := Coalesce(num(f.props.oneway), 0);
      var oneway := ow <> 0;
      var ramp := Float(Coalesce(num(f.props.ramp), 0)) <> 0;
      var rsub := 0;
      if cls = RC_SERVICE then
      begin
        if not IsUndef(f.props.service) then rsub := 1;
      end else if (cls = RC_PATH) and (sub = 'pedestrian') then rsub := 1;
      for var j := 0 to ArrLen(f.rings) - 1 do
      begin
        var pts := f.rings[j];
        if ArrLen(pts) < 2 then continue;
        var q: Variant;
        if k = 1 then q := pts.slice() else q := scalePts(pts, k);
        if ow < 0 then q.reverse();
        var rd := NewObj;
        rd.pts := q; rd.cls := cls; rd.brunnel := brunnel; rd.layer := layer;
        rd.oneway := oneway; rd.ramp := ramp; rd.sub := rsub;
        vt.roads.push(rd);
      end;
    end;
  end;
  for var pass := 0 to 1 do
  begin
    var isCover := pass = 0;
    var lay: Variant;
    if isCover then lay := L.landcover else lay := L.landuse;
    if not Truthy(lay) then continue;
    var k := Float(vt.extent) / Float(lay.extent);
    var fs := lay.features;
    for var i := 0 to ArrLen(fs) - 1 do
    begin
      var f := fs[i];
      if f.kind <> 3 then continue;
      var cls := JStr(OrElse(f.props['class'], ''));
      var sub := JStr(OrElse(f.props.subclass, ''));
      var kind := 0;
      if isCover then
      begin
        if cls = 'wood' then kind := LC_WOOD
        else if (sub = 'scrub') or (sub = 'heath') then kind := LC_SCRUB
        else if cls = 'grass' then kind := LC_GRASS
        else if cls = 'farmland' then kind := LC_FARM
        else if cls = 'wetland' then kind := LC_WET
        else if cls = 'rock' then kind := LC_ROCK
        else if (cls = 'sand') or (cls = 'ice') then kind := LC_BARE;
      end else
      begin
        if strIn(cls, ['residential', 'suburb', 'neighbourhood', 'quarter']) then kind := LU_RESIDENTIAL
        else if (cls = 'commercial') or (cls = 'retail') then kind := LU_COMMERCIAL
        else if (cls = 'industrial') or (cls = 'railway') or (cls = 'garages') then kind := LU_INDUSTRIAL
        else if strIn(cls, ['pitch', 'playground', 'track', 'stadium']) then kind := LU_OPEN;
      end;
      if kind = 0 then continue;
      var rings: Variant;
      if k = 1 then rings := f.rings else rings := scaleRings(f.rings, k);
      if isCover then vt.landcover.push([Variant(kind), rings])
      else vt.landuse.push([Variant(kind), rings]);
    end;
  end;
  if Truthy(L.aeroway) then
  begin
    var k := Float(vt.extent) / Float(L.aeroway.extent);
    var fs := L.aeroway.features;
    for var i := 0 to ArrLen(fs) - 1 do
    begin
      var f := fs[i];
      var cls := JStr(OrElse(f.props['class'], ''));
      if (f.kind = 2) and ((cls = 'runway') or (cls = 'taxiway')) then
      begin
        // (no airport database in the worker: typical widths)
        for var j := 0 to ArrLen(f.rings) - 1 do
        begin
          var pts := f.rings[j];
          if ArrLen(pts) < 2 then continue;
          var al := NewObj;
          al.pts := scalePts(pts, k);
          al.runway := cls = 'runway';
          al.name := OrElse(f.props.ref, '');
          if cls = 'runway' then al.width := 45 else al.width := 20;
          vt.aeroLines.push(al);
        end;
      end else if (f.kind = 3) and strIn(cls, ['apron', 'runway', 'taxiway', 'helipad', 'aerodrome']) then
      begin
        var kind: Integer;
        if cls = 'apron' then kind := AP_APRON
        else if cls = 'runway' then kind := AP_RUNWAY
        else if cls = 'taxiway' then kind := AP_TAXIWAY
        else if cls = 'aerodrome' then kind := AP_GROUNDS
        else kind := AP_HELIPAD;
        var polys := splitPolys(f.rings, k);
        for var j := 0 to ArrLen(polys) - 1 do vt.aeroPolys.push([Variant(kind), polys[j]]);
      end;
    end;
  end;
  result := vt;
end;

//#############################################################################
// fetching
//#############################################################################

function vecTemplate: Variant;
begin
  var f: Variant;
  asm @f = fetch; end;
  result := vecTemplate(f);
end;

function vecTemplate(fetchFn: Variant): Variant;
begin
  if not Truthy(template) then
  begin
    template := CallFn(fetchFn, 'https://tiles.openfreemap.org/planet')
      .then(function (r: Variant): Variant begin result := r.json(); end)
      .then(function (j: Variant): Variant
        begin
          if not Truthy(j.tiles) or not Truthy(j.tiles[0]) then JSThrow('no vector tile endpoint');
          result := j.tiles[0];
        end)
      .catch(function (e: Variant): Variant
        begin
          template := JNull;
          JSRethrow(e);
        end);
  end;
  result := template;
end;

function fetchVector(z, x, y: Integer): Variant;
begin
  var f: Variant;
  asm @f = fetch; end;
  result := fetchVector(z, x, y, f);
end;

function fetchVector(z, x, y: Integer; fetchFn: Variant): Variant;
begin
  result := vecTemplate(fetchFn)
    .then(function (t: Variant): Variant
      begin
        result := CallFn(fetchFn, t.replace('{z}', z).replace('{x}', x).replace('{y}', y));
      end)
    .then(function (res: Variant): Variant
      begin
        if (res.status = 404) or (res.status = 204) then exit(vector(NewObj));
        if not Truthy(res.ok) then JSThrow('vector tile ' + JStr(res.status));
        result := res.arrayBuffer()
          .then(function (ab: Variant): Variant begin result := maybeGunzip(U8(ab)); end)
          .then(function (data: Variant): Variant begin result := vector(decode(data, VEC_LAYERS)); end);
      end);
end;

procedure mvtRaster(buf: Variant; w: Integer; ext: Float; rings: Variant; value: Integer; mode: String = 'max');
begin
  raster(buf, w, ext, rings, value, mode);
end;

end.
