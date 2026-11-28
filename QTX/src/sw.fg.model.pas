unit sw.fg.model;

// 1:1 port of NativeJS/src/fg/model.js
// FlightGear 3D models: an imported aircraft's own exterior (and cockpit), as
// its authors built it, turned into one of our models (port of src/fgmodel.rs).
//
// A FlightGear aircraft describes its looks in a model file (XML) that names
// an AC3D mesh (`.ac`), places other models (gear, propellers, instruments)
// with offsets, and animates named objects from properties. We read the meshes
// and their textures, turn each animation we can drive into a piece hinged or
// sliding the same way (sw.airframe Anim), evaluate the others at rest, and place
// the whole thing in our body frame: the model's origin sits at `fgModel.origin`.
//
// Frames: AC3D files are y-up; FlightGear's model frame is x aft, y right,
// z up (an AC point (x, y, z) is (x, -z, y) there); ours is +X right, +Y up,
// -Z forward (FlightGear (x, y, z) is (y, z, x) here).
//
// Files come through `get(path)` (text or null) and `getBytes(path)` (Uint8Array
// or null), JS functions giving values or promises. Textures are decoded by the
// caller (`decode(bytes, path)`, a promise of an image); SGI images are decoded here.
// The AC3D file and the animation definitions are JS objects as in the original.

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.airframe, sw.aircraft.spec, sw.fg.xml, sw.fg.import;

const
  // Material id (vertex mat.x) of a textured surface
  M_TEX = 18;
  P_TEX_GLASS = 25;
  // The shader variant (shaders KIND) imported models are drawn with.
  FG_KIND = 9;

// An AC3D file: { mats: [{rgb, emis, shi, trans}], objs: [{name, depth, texture, texrep, texoff, crease, verts, surfs, parent}] }
function parseAc(text: String): Variant;
// An SGI image: { width, height, data (RGBA, top row first) } or null.
function readSgi(d: Variant): Variant;
// A FlightGear property as one of our drive inputs and what one unit of it is in ours: [Input, unit] or null.
function inputOf(prop: String; fgm: Variant): Variant;
// A condition with every property at rest: [value, fast|null].
function condition(n: TXml): Variant;
// FlightGear model frame to our body frame (without the origin shift).
function fgToBody(const v: TVec): TVec;
// Reads an imported aircraft's model and builds ours from it (a promise of { model, images, size, warn, triangles }).
// files: { get, getBytes, decode }
function buildFgModel(fgm, files: Variant): Variant;

implementation

function D2R: Float; begin result := PI / 180; end;

// ------------------------------------------------------------------ AC3D

function parseAc(text: String): Variant;
begin
  var lines: Variant;
  asm @lines = (@text).split(/\r?\n/); end;
  if not Truthy(Variant(JStr(OrElse(lines[0], ''))).startsWith('AC3D')) then JSThrow('keine AC3D-Datei');
  var li := 1;
  var nextL := function: Variant
    begin
      if li < ArrLen(lines) then
      begin
        result := lines[li];
        li := li + 1;
      end
      else result := JNull;
    end;
  var mats := NewArr;
  var objs := NewArr;
  // [object index, kids still to come, its transform]
  var stack := NewArr;
  var fl := function (t: Variant; i: Integer): Float
    begin
      var v := JParseFloat(t[i]);
      if IsFiniteJS(v) then result := JNum(v) else result := 0;
    end;
  var int := function (t: Variant; i: Integer): Integer
    begin
      var v: Variant;
      asm @v = parseInt((@t)[@i], 10); end;
      if IsFiniteJS(v) and (JNum(v) > 0) then result := Round(JNum(v)) else result := 0;
    end;
  var quoted := function (l: Variant): String
    begin
      var a := Integer(l.indexOf('"')) + 1;
      var b := Integer(l.lastIndexOf('"'));
      if (b >= a) and (a > 0) then result := JStr(l.slice(a, b)) else result := JStr(l.slice(a));
    end;
  var ws := function (l: Variant): Variant
    begin
      asm @result = String(@l).trim().split(/\s+/); end;
    end;
  var line := nextL();
  while not IsNullish(line) do
  begin
    var t := ws(line);
    if JStr(t[0]) = 'MATERIAL' then
    begin
      // MATERIAL "name" rgb r g b amb r g b emis r g b spec r g b shi n trans t
      var w := ws(line.slice(Integer(line.lastIndexOf('"')) + 1));
      var atK := lambda (k: String): Integer => Integer(w.indexOf(k));
      var matV3 := function (k: String; const d: TVec): TVec
        begin
          var i := atK(k);
          if i >= 0 then result := [fl(w, i + 1), fl(w, i + 2), fl(w, i + 3)] else result := d;
        end;
      var shi: Float := 32;
      if atK('shi') >= 0 then shi := fl(w, atK('shi') + 1);
      var trans: Float := 0;
      if atK('trans') >= 0 then trans := fl(w, atK('trans') + 1);
      mats.push(O(['rgb', matV3('rgb', V3(1, 1, 1)), 'emis', matV3('emis', V3(0, 0, 0)), 'shi', shi, 'trans', trans]));
    end
    else if JStr(t[0]) = 'OBJECT' then
    begin
      // the parents whose kids are all read
      while (ArrLen(stack) > 0) and (JNum(stack[ArrLen(stack) - 1][1]) = 0) do stack.pop();
      var top: Variant := JNull;
      if ArrLen(stack) > 0 then top := stack[ArrLen(stack) - 1];
      var parent: Variant := JNull;
      var parentM: TMat4 := M4I;
      if Truthy(top) then
      begin
        parent := top[0];
        parentM := TMat4(top[2]);
        top[1] := JNum(top[1]) - 1;
      end;
      var o := O(['name', '', 'depth', ArrLen(stack), 'texture', JNull, 'texrep', V2(1, 1), 'texoff', V2(0, 0), 'crease', 61, 'verts', NewArr, 'surfs', NewArr, 'parent', parent]);
      var loc: TVec := [0.0, 0.0, 0.0];
      var rot: TFloatArray := [];
      var hasRot := false;
      var local: TVecArray := [];
      var kids := 0;
      var l := nextL();
      while not IsNullish(l) do
      begin
        var w := ws(l);
        var k := JStr(w[0]);
        if k = 'name' then o.name := quoted(l)
        else if k = 'data' then
        begin
          // n characters follow, possibly over several lines
          var n := int(w, 1);
          while n > 0 do
          begin
            var d := nextL();
            if IsNullish(d) then break;
            n := n - (ArrLen(d) + 1);
          end;
        end
        else if k = 'texture' then o.texture := quoted(l)
        else if k = 'texrep' then o.texrep := V2(fl(w, 1), fl(w, 2))
        else if k = 'texoff' then o.texoff := V2(fl(w, 1), fl(w, 2))
        else if k = 'crease' then o.crease := fl(w, 1)
        else if k = 'loc' then loc := [fl(w, 1), fl(w, 2), fl(w, 3)]
        else if k = 'rot' then
        begin
          rot := [];
          hasRot := true;
          for var i := 0 to Max(Min(ArrLen(w) - 1, 9), 0) - 1 do rot.Add(fl(w, i + 1));
        end
        else if k = 'numvert' then
        begin
          var n := int(w, 1);
          for var i := 0 to n - 1 do
          begin
            var v := ws(OrElse(nextL(), ''));
            local.Add([fl(v, 0), fl(v, 1), fl(v, 2)]);
          end;
        end
        else if k = 'numsurf' then
        begin
          var n := int(w, 1);
          for var i := 0 to n - 1 do
          begin
            var flags := 0; var mat := 0;
            var refs := NewArr;
            var sl := nextL();
            while not IsNullish(sl) do
            begin
              var sw := ws(sl);
              var s0 := JStr(sw[0]);
              if s0 = 'SURF' then
              begin
                asm @flags = parseInt(((@sw)[1] || '0').replace(/^0x/i, ''), 16) || 0; end;
              end
              else if s0 = 'mat' then mat := int(sw, 1)
              else if s0 = 'refs' then
              begin
                var kr := int(sw, 1);
                for var r := 0 to kr - 1 do
                begin
                  var rr := ws(OrElse(nextL(), ''));
                  var ri: Integer;
                  asm @ri = parseInt((@rr)[0], 10) || 0; end;
                  refs.push(Arr([ri, fl(rr, 1), fl(rr, 2)]));
                end;
                break;
              end;
              sl := nextL();
            end;
            o.surfs.push(Arr([mat, flags, refs]));
          end;
        end
        else if k = 'kids' then
        begin
          kids := int(w, 1);
          break;
        end;
        l := nextL();
      end;
      // AC3D: an object's vertices are relative to its location (and
      // rotation), its location to its parent's. (rot's rows, as written, map the vertex.)
      var m := m4Mul(parentM, m4Translation(loc));
      if hasRot then
      begin
        var r := M4I;
        for var row := 0 to 2 do
          for var col := 0 to 2 do
          begin
            var x: Float := 0;
            if row * 3 + col < rot.Length then x := rot[row * 3 + col] else x := NaN;
            r[col * 4 + row] := x;
          end;
        m := m4Mul(m, r);
      end;
      var vs := NewArr;
      for var v in local do vs.push(m4Point(m, v));
      o.verts := vs;
      objs.push(o);
      stack.push(Arr([ArrLen(objs) - 1, kids, Variant(m)]));
    end;
    line := nextL();
  end;
  result := O(['mats', mats, 'objs', objs]);
end;

// ------------------------------------------------------------------ textures

function readSgi(d: Variant): Variant;
begin
  asm
    {
    const dd = @d;
    @result = (() => {
      const SGI_MAX_PIXELS = 8192 * 8192;
      if (!dd || dd.length < 512 || ((dd[0] << 8) | dd[1]) !== 474) return null;
      const rle = dd[2] === 1;
      if (dd[3] !== 1) return null; // only 8 bits a channel
      const w = (dd[6] << 8) | dd[7], h = (dd[8] << 8) | dd[9], zs = Math.max((dd[10] << 8) | dd[11], 1);
      if (!w || !h || zs > 4 || w * h > SGI_MAX_PIXELS) return null;
      const ch = Array.from({ length: zs }, () => new Uint8Array(w * h));
      if (rle) {
        if (dd.length < 512 + h * zs * 8) return null;
        const tab = (i) => {
          const o = 512 + i * 4;
          return ((dd[o] << 24) >>> 0) + (dd[o + 1] << 16) + (dd[o + 2] << 8) + dd[o + 3];
        };
        for (let z = 0; z < zs; z++) {
          for (let y = 0; y < h; y++) {
            let p = tab(y + z * h);
            const row = ch[z].subarray(y * w, (y + 1) * w);
            let x = 0;
            while (p < dd.length && x < w) {
              const b = dd[p++];
              const n = b & 127;
              if (n === 0) break;
              if (b & 128) {
                for (let i = 0; i < n; i++, x++, p++) if (x < w && p < dd.length) row[x] = dd[p];
              } else {
                if (p >= dd.length) return null;
                const v = dd[p++];
                for (let i = 0; i < n; i++, x++) if (x < w) row[x] = v;
              }
            }
          }
        }
      } else {
        for (let z = 0; z < zs; z++) {
          const o = 512 + z * w * h;
          if (o + w * h > dd.length) return null;
          ch[z].set(dd.subarray(o, o + w * h));
        }
      }
      // (rows run bottom to top)
      const data = new Uint8ClampedArray(w * h * 4);
      for (let y = 0; y < h; y++) {
        for (let x = 0; x < w; x++) {
          const i = (h - 1 - y) * w + x;
          const o = (y * w + x) * 4;
          const c = (k) => ch[Math.min(k, zs - 1)][i];
          if (zs <= 2) {
            data[o] = data[o + 1] = data[o + 2] = ch[0][i];
            data[o + 3] = zs === 2 ? ch[1][i] : 255;
          } else {
            data[o] = c(0);
            data[o + 1] = c(1);
            data[o + 2] = c(2);
            data[o + 3] = zs === 4 ? c(3) : 255;
          }
        }
      }
      return { width: w, height: h, data };
    })();
    }
  end;
end;

// ------------------------------------------------------------------ model files

function numC(n: TXml; const k: String): Variant;
begin
  var c := child(n, k);
  if not Assigned(c) then exit(JNull);
  var v := JParseFloat(c.text);
  if IsFiniteJS(v) then result := v else result := JNull;
end;

function numOr(n: TXml; const k: String; d: Float): Float;
begin
  var v := numC(n, k);
  if IsNullish(v) then result := d else result := JNum(v);
end;

function txt(n: TXml; const k: String): Variant;
begin
  var c := child(n, k);
  if Assigned(c) then result := Variant(c.text).trim() else result := JNull;
end;

function io(input: TInput; u: Float): Variant;
begin
  result := Arr([Variant(input), u]);
end;

function inputOf(prop: String; fgm: Variant): Variant;
begin
  var p: String;
  asm @p = (@prop).trim().replace(/^\/+/, ''); end;
  var idx := function (s: String): Integer
    begin
      asm { const m = /\[(\d+)\]/.exec(@s); @result = m ? parseInt(m[1], 10) : 0; } end;
    end;
  var leg := function (s: String): Integer
    begin
      var part: String;
      asm @part = (@s).split('/')[1] || ''; end;
      result := Min(idx(part), MAX_GEAR - 1);
    end;
  if p = 'surface-positions/elevator-pos-norm' then exit(io(Input.Elevator, 1));
  if p = 'surface-positions/rudder-pos-norm' then exit(io(Input.Rudder, 1));
  if p = 'surface-positions/left-aileron-pos-norm' then exit(io(Input.Aileron(-1), 1));
  if p = 'surface-positions/right-aileron-pos-norm' then exit(io(Input.Aileron(1), 1));
  if p = 'surface-positions/aileron-pos-norm' then exit(io(Input.Roll, 1));
  if (p = 'surface-positions/flap-pos-norm') or (p = 'surface-positions/left-flap-pos-norm') or (p = 'surface-positions/right-flap-pos-norm') then exit(io(Input.Flaps, 1));
  if p = 'surface-positions/slat-pos-norm' then exit(io(Input.Slats, 1));
  if (p = 'surface-positions/speedbrake-pos-norm') or (p = 'surface-positions/spoiler-pos-norm') then exit(io(Input.Spoiler(1), 1));
  if p = 'surface-positions/left-spoiler-pos-norm' then exit(io(Input.Spoiler(-1), 1));
  if p = 'surface-positions/right-spoiler-pos-norm' then exit(io(Input.Spoiler(1), 1));
  if p = 'controls/flight/elevator' then exit(io(Input.Pitch, 1));
  if p = 'controls/flight/aileron' then exit(io(Input.Roll, 1));
  if p = 'controls/flight/rudder' then exit(io(Input.Yaw, 1));
  if (p = 'controls/engines/engine/throttle') or (p = 'controls/engines/engine[0]/throttle') then exit(io(Input.Throttle, 1));
  if p = 'gear/gear/position-norm' then exit(io(Input.Gear, 1));
  var pv: Variant := p;
  var g := Truthy(pv.startsWith('gear/gear'));
  if g and Truthy(pv.endsWith('/position-norm')) then exit(io(Input.Gear, 1));
  if Truthy(pv.startsWith('controls/gear/gear-down')) then exit(io(Input.Gear, 1));
  if g and Truthy(pv.endsWith('/steering-norm')) then exit(io(Input.Steer, 1 / Max(JNum(OrElse(fgm.steerMax, 0.5)), 1e-3)));
  if g and Truthy(pv.endsWith('/compression-norm')) then
  begin
    var n := leg(p);
    var tr: Variant := Undefined;
    if Truthy(fgm.travel) then tr := fgm.travel[n];
    exit(io(Input.Compress(n), 1 / Max(JNum(Coalesce(tr, 0.2)), 0.01)));
  end;
  if g and Truthy(pv.endsWith('/compression-m')) then exit(io(Input.Compress(leg(p)), 1));
  if g and Truthy(pv.endsWith('/compression-ft')) then exit(io(Input.Compress(leg(p)), RT(1) / 0.3048));
  if g and (Truthy(pv.endsWith('/rollspeed-ms')) or Truthy(pv.endsWith('/wow'))) then exit(io(Input.Wheel(leg(p)), 1));
  if Truthy(pv.startsWith('engines/engine')) and Truthy(pv.endsWith('/reverser-pos-norm')) then exit(io(Input.Reverser, 1));
  if Truthy(pv.startsWith('engines/engine')) and (Truthy(pv.endsWith('/rpm')) or Truthy(pv.endsWith('/n1')) or Truthy(pv.endsWith('/n2')) or Truthy(pv.includes('propeller'))) then exit(io(Input.Prop, 1));
  result := JNull;
end;

function condEval(n: TXml; st: Variant): Boolean;
begin
  var kids := n.children;
  var tag := n.tag;
  if (tag = 'condition') or (tag = 'and') then
  begin
    for var c in kids do if not condEval(c, st) then exit(false);
    exit(true);
  end;
  if tag = 'or' then
  begin
    for var c in kids do if condEval(c, st) then exit(true);
    exit(false);
  end;
  if tag = 'not' then
  begin
    for var c in kids do if not condEval(c, st) then exit(true);
    exit(false);
  end;
  if (tag = 'equals') or (tag = 'not-equals') or (tag = 'greater-than') or (tag = 'greater-than-equals') or (tag = 'less-than') or (tag = 'less-than-equals') then
  begin
    var props: array of String := [];
    for var c in kids do if c.tag = 'property' then props.Add(c.text);
    var val := '0';
    for var c in kids do
      if c.tag = 'value' then
      begin
        if c.text <> '' then val := c.text;
        break;
      end;
    val := Variant(val).trim();
    var x: Float := 0;
    var pv := JParseFloat(val);
    var y: Float := 0;
    if props.Length > 1 then y := 0
    else if IsFiniteJS(pv) then y := JNum(pv)
    else if val.ToLower = 'true' then y := 1;
    var fastProp := false;
    for var pp in props do
      if Truthy(Variant(pp).includes('rpm')) or Truthy(Variant(pp).includes('/n1')) or Truthy(Variant(pp).includes('propeller')) then fastProp := true;
    if fastProp then
      // (a blur shown above some speed, even below another, is a fast one)
      st.fast := Truthy(st.fast) or Truthy(Variant(tag).startsWith('greater'));
    if tag = 'equals' then exit(Abs(x - y) < 1e-9);
    if tag = 'not-equals' then exit(Abs(x - y) >= 1e-9);
    if tag = 'greater-than' then exit(x > y);
    if tag = 'greater-than-equals' then exit(x >= y);
    if tag = 'less-than' then exit(x < y);
    exit(x <= y);
  end;
  if tag = 'property' then exit(false);
  result := true;
end;

function condition(n: TXml): Variant;
begin
  var st := O(['fast', JNull]);
  var v := condEval(n, st);
  result := Arr([v, st.fast]);
end;

function rotM(const axis: TVec; a: Float): TMat4;
begin
  result := m4RotTrans(qAxisAngle(axis, a), [0.0, 0.0, 0.0]);
end;

// `<offsets>` as a transform (FlightGear axes: pitch about y, roll about x, heading about z).
function offsets(o: TXml): TMat4;
begin
  if not Assigned(o) then exit(M4I);
  var t := m4Translation([numOr(o, 'x-m', 0), numOr(o, 'y-m', 0), numOr(o, 'z-m', 0)]);
  var h := rotM([0.0, 0.0, 1.0], numOr(o, 'heading-deg', 0) * D2R);
  var pt := rotM([0.0, 1.0, 0.0], -numOr(o, 'pitch-deg', 0) * D2R);
  var r := rotM([1.0, 0.0, 0.0], numOr(o, 'roll-deg', 0) * D2R);
  result := m4Mul(m4Mul(m4Mul(t, h), pt), r);
end;

// AC3D frame (y up) to FlightGear's (z up).
function AC_TO_FG: TMat4;
begin
  result := [1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0];
end;

const
  MAX_LOADS = 512;

function notAircraft(const pl: String): Boolean;
begin
  for var k in ['light', 'effects', 'tug', 'immat', 'walker', 'human', 'procedural', 'pushback', 'chock', 'cone', 'ground', 'flag', 'smoke', 'contrail', 'vapour', 'vapor', 'fire'] do
    if Truthy(Variant(pl).includes(k)) then exit(true);
  result := false;
end;

// (the parsing in functions of their own: a function with try cannot exit early, see CLAUDE.md)
function tryParseXml(const text: String): TXml;
begin
  try
    result := parseXml(text);
  except
    result := nil;
  end;
end;

function tryParseAc(const text: String; var err: String): Variant;
begin
  err := '';
  try
    result := parseAc(text);
  except
    on e: Exception do
    begin
      err := ErrText(e);
      result := JNull;
    end;
  end;
end;

type
  TLoader = class
  public
    get, fgm: Variant;
    stack: array of String;
    loads: Integer;
    // [ac, dir, xf]
    acs: Variant;
    // { ac, idx, chain: [[[level, depth, order], animId]] }
    objs: Variant;
    anims: Variant;
    order: Integer;
    warn: Variant;
    constructor Create(aget, afgm: Variant);
    function resolve(const fileName: String; p: Variant): Variant;
    function load(path: Variant; const xf: TMat4; level: Integer): Variant;
    function anim(a: TXml; const ty: String; const xf: TMat4): Variant;
    function loadAc(const path: String; const xf: TMat4): Variant;
  end;

constructor TLoader.Create(aget, afgm: Variant);
begin
  get := aget;
  fgm := afgm;
  stack := [];
  loads := 0;
  acs := NewArr;
  objs := NewArr;
  anims := NewArr;
  order := 0;
  warn := NewArr;
end;

function TLoader.resolve(const fileName: String; p: Variant): Variant;
begin
  result := relPath(fileName, p, JStr(OrElse(fgm.folder, '')));
end;

procedure addNames(names: Variant; k: Variant; v: Variant);
begin
  asm
    {
    if (!(@names).has(@k)) (@names).set(@k, []);
    (@names).get(@k).push(...(@v));
    }
  end;
end;

function TLoader.load(path: Variant; const xf: TMat4; level: Integer): Variant;
var
  names, depthOf, mine: Variant;
  xf2: TMat4;
  fileName: String;
  root: TXml;
begin
  if (level > 8) or (loads >= MAX_LOADS) then exit(Resolved(NewArr));
  if IsNullish(path) then exit(Resolved(NewArr));
  fileName := JStr(path);
  for var s in stack do if s = fileName then exit(Resolved(NewArr));
  loads := loads + 1;
  var isAc: Boolean;
  asm @isAc = /\.ac$/i.test(@fileName); end;
  if isAc then exit(loadAc(fileName, xf).then(lambda (r: Variant): Variant => OrElse(OrElse(r, NewArr)[0], NewArr)));
  result := callGet(get, fileName).then(function (text: Variant): Variant
    begin
      if IsNullish(text) then
      begin
        warn.push(fileName + ': nicht lesbar');
        exit(NewArr);
      end;
      root := tryParseXml(JStr(text));
      if not Assigned(root) then
      begin
        warn.push(fileName + ': fehlerhaftes XML');
        exit(NewArr);
      end;
      stack.Add(fileName);
      xf2 := m4Mul(xf, offsets(child(root, 'offsets')));
      mine := NewArr;
      // name -> objects, for this file's animations
      names := NewMap;
      depthOf := NewMap;
      var p := txt(root, 'path');
      var first: Variant := Resolved(JNull);
      if Truthy(p) then
      begin
        var q := resolve(fileName, p);
        if Truthy(q) then first := loadAc(JStr(q), xf2);
      end;
      result := first.then(function (r: Variant): Variant
        begin
          if Truthy(r) then
          begin
            var objsR := r[0]; var byName := r[1];
            for var i := 0 to ArrLen(objsR) - 1 do mine.push(objsR[i]);
            var ents: Variant;
            asm @ents = [...(@byName)]; end;
            for var ei := 0 to ArrLen(ents) - 1 do addNames(names, ents[ei][0], ents[ei][1]);
            for var i := 0 to ArrLen(objsR) - 1 do
            begin
              var ob := objs[objsR[i]];
              depthOf.set(objsR[i], acs[ob.ac][0].objs[ob.idx].depth);
            end;
          end;
          var models := childrenOf(root, 'model');
          result := pSeq(models.Length, function (mi: Integer): Variant
            begin
              var m := models[mi];
              var mp := txt(m, 'path');
              if not Truthy(mp) then exit(Undefined);
              var pl := JStr(mp).ToLower;
              if notAircraft(pl) then exit(Undefined);
              var q := resolve(fileName, mp);
              if not Truthy(q) then exit(Undefined);
              result := load(q, m4Mul(xf2, offsets(child(m, 'offsets'))), level + 1).then(function (sub: Variant): Variant
                begin
                  var n := txt(m, 'name');
                  if Truthy(n) then addNames(names, n, sub);
                  for var i := 0 to ArrLen(sub) - 1 do depthOf.set(sub[i], 0);
                  for var i := 0 to ArrLen(sub) - 1 do mine.push(sub[i]);
                  result := Undefined;
                end);
            end).then(function (z: Variant): Variant
            begin
              // its animations, in order
              for var a in childrenOf(root, 'animation') do
              begin
                var targets := NewArr;
                for var c in childrenOf(a, 'object-name') do targets.push(Variant(c.text).trim());
                var objsA: Variant;
                asm
                  {
                  const nm = @names;
                  @objsA = [...new Set((@targets).flatMap((t) => nm.get(t) || []))].sort((x, y) => x - y);
                  }
                end;
                var def := anim(a, JStr(OrElse(txt(a, 'type'), '')), xf2);
                var n := txt(a, 'name');
                // (later animations may name the group this one made)
                if Truthy(n) then addNames(names, n, objsA);
                if not Truthy(def) then continue;
                var id := ArrLen(anims);
                anims.push(def);
                order := order + 1;
                // (deeper objects' own animations act inside their parents')
                var dmin: Integer;
                var dOf := depthOf; var ordN := order;
                asm
                  {
                  const nm = @names;
                  const ds = (@targets).flatMap((t) => nm.get(t) || []).map((o) => (@dOf).get(o)).filter((d) => d !== undefined);
                  @dmin = ds.length ? Math.min(...ds) : 0;
                  }
                end;
                for var i := 0 to ArrLen(objsA) - 1 do objs[objsA[i]].chain.push(Arr([Arr([level, dmin, ordN]), id]));
              end;
              stack.SetLength(stack.Length - 1);
              result := mine;
            end);
        end);
    end);
end;

function TLoader.anim(a: TXml; const ty: String; const xf: TMat4): Variant;
begin
  var kind := '';
  if (ty = 'rotate') or (ty = 'spin') then kind := 'rotate'
  else if ty = 'translate' then kind := 'translate'
  else if ty = 'select' then kind := 'select';
  if kind = '' then exit(JNull);
  var d := O(['kind', kind, 'center', V3(0, 0, 0), 'axis', V3(1, 0, 0), 'drive', JNull, 'rest', 0, 'vis', JNull, 'shown', true, 'prop', false, 'gearLeg', JNull, 'surface', JNull]);
  if kind = 'select' then
  begin
    var c := child(a, 'condition');
    if not Assigned(c) then exit(JNull);
    var cv := condition(c);
    d.shown := cv[0];
    if not IsNullish(cv[1]) then
    begin
      if Truthy(cv[1]) then d.vis := Vis_FastProp else d.vis := Vis_SlowProp;
      d.shown := true;
      d.prop := true;
    end;
    exit(d);
  end;
  // centre and axis: <center> and <axis>, or the axis as two points (whose middle is the centre)
  var center: TVec := [0.0, 0.0, 0.0];
  var axis: TVec := [1.0, 0.0, 0.0];
  var c := child(a, 'center');
  if Assigned(c) then center := [numOr(c, 'x-m', 0), numOr(c, 'y-m', 0), numOr(c, 'z-m', 0)];
  var ax := child(a, 'axis');
  if Assigned(ax) then
  begin
    if not IsNullish(numC(ax, 'x1-m')) or not IsNullish(numC(ax, 'x2-m')) then
    begin
      var p1: TVec := [numOr(ax, 'x1-m', 0), numOr(ax, 'y1-m', 0), numOr(ax, 'z1-m', 0)];
      var p2: TVec := [numOr(ax, 'x2-m', 0), numOr(ax, 'y2-m', 0), numOr(ax, 'z2-m', 0)];
      axis := [p2[0] - p1[0], p2[1] - p1[1], p2[2] - p1[2]];
      if not Assigned(c) then center := [(p1[0] + p2[0]) / 2, (p1[1] + p2[1]) / 2, (p1[2] + p2[2]) / 2];
    end
    else axis := [numOr(ax, 'x', 0), numOr(ax, 'y', 0), numOr(ax, 'z', 0)];
  end;
  if axis[0] * axis[0] + axis[1] * axis[1] + axis[2] * axis[2] < 1e-12 then exit(JNull);
  d.center := m4Point(xf, center);
  d.axis := normalize(m4Vector(xf, axis));
  var deg := kind = 'rotate';
  var factor := numOr(a, 'factor', 1);
  var offset: Float;
  if deg then offset := numOr(a, 'offset-deg', 0) else offset := numOr(a, 'offset-m', 0);
  var it := child(a, 'interpolation');
  var table: TVecArray := [];
  if Assigned(it) then
    for var e in childrenOf(it, 'entry') do
    begin
      var x := numC(e, 'ind'); var y := numC(e, 'dep');
      if not IsNullish(x) and not IsNullish(y) then table.Add([JNum(x), JNum(y)]);
    end;
  var prop := JStr(OrElse(txt(a, 'property'), ''));
  var spin := ty = 'spin';
  var atRest := function (x: Float): Float
    begin
      if table.Length >= 2 then
      begin
        var y := table[0][1];
        for var i := 0 to table.Length - 2 do
        begin
          var x0 := table[i][0]; var y0 := table[i][1]; var x1 := table[i + 1][0]; var y1 := table[i + 1][1];
          if (x >= x0) and (x <= x1) then
          begin
            var f: Float := 0;
            if x1 > x0 then f := (x - x0) / (x1 - x0);
            exit(y0 + (y1 - y0) * f);
          end;
          y := y1;
        end;
        if x < table[0][0] then exit(table[0][1]);
        exit(y);
      end;
      result := offset + factor * x;
    end;
  var pl: Variant := prop.ToLower;
  if Truthy(pl.includes('gear/gear')) then
  begin
    var lg: Integer;
    asm { const m = /gear\/gear\[?(\d*)/.exec(@pl); @lg = parseInt((m && m[1]) || '0', 10) || 0; } end;
    d.gearLeg := Min(lg, MAX_GEAR - 1);
  end;
  if Truthy(pl.includes('rpm')) or Truthy(pl.includes('propeller')) or Truthy(pl.includes('/n1')) then d.prop := spin or Truthy(pl.includes('rpm'));
  if Truthy(pl.includes('left-aileron')) then d.surface := Variant(Role.Aileron(0))
  else if Truthy(pl.includes('right-aileron')) then d.surface := Variant(Role.Aileron(1))
  else if Truthy(pl.includes('elevator-pos')) then d.surface := Variant(Role.Elevator)
  else if Truthy(pl.includes('rudder-pos')) then d.surface := Variant(Role.Rudder)
  else d.surface := JNull;
  if spin then d.rest := 0 else d.rest := atRest(0);
  var k: Float := 1;
  if deg then k := D2R;
  var iov := inputOf(prop, fgm);
  if Truthy(iov) then
  begin
    var input: TInput;
    asm @input = (@iov)[0]; end;
    var unitV := JNum(iov[1]);
    var drive: TDrive;
    if spin then
    begin
      // a turning propeller or wheel: our angle, in the direction it turns
      var sg := MathSign(factor);
      if sg = 0 then sg := 1;
      drive := TDrive.Make(input, sg);
    end
    else if table.Length >= 2 then
    begin
      // a table: a ramp from where it starts changing to where it stops, or up and back down
      var x0 := table[0][0]; var x1 := table[table.Length - 1][0];
      var y0 := table[0][1]; var y1 := table[table.Length - 1][1];
      var pkI := 0;
      for var i := 1 to table.Length - 1 do if Abs(table[i][1] - y0) > Abs(table[pkI][1] - y0) then pkI := i;
      var pk := table[pkI][1];
      var s := lambda (x: Float): Float => x / unitV;
      if (Abs(y1 - y0) < 1e-4) and (Abs(pk - y0) > 1e-4) then
      begin
        var a0 := x0;
        for var i := pkI downto 0 do
          if Abs(table[i][1] - y0) < 1e-4 then
          begin
            a0 := table[i][0];
            break;
          end;
        var d1 := x1;
        for var i := pkI to table.Length - 1 do
          if Abs(table[i][1] - y0) < 1e-4 then
          begin
            d1 := table[i][0];
            break;
          end;
        var pkx := table[pkI][0];
        drive := TDrive.Make(input, (pk - y0) * k).pulse(s(a0), s(pkx), s(pkx), s(d1)).offset(y0 * k);
      end
      else if table.Length = 2 then
      begin
        // y0 + (y1 - y0) (x - x0) / (x1 - x0), in our units
        var g := ((y1 - y0) / Max(x1 - x0, 1e-6)) * unitV;
        drive := TDrive.Make(input, g * k).offset((y0 - (g / unitV) * x0) * k);
      end
      else
      begin
        var fi := -1;
        for var i := 0 to table.Length - 1 do
          if Abs(table[i][1] - y0) > 1e-4 then
          begin
            fi := i;
            break;
          end;
        var first := x0;
        if fi > 0 then first := table[fi - 1][0];
        var li := -1;
        for var i := table.Length - 1 downto 0 do
          if Abs(table[i][1] - y1) > 1e-4 then
          begin
            li := i;
            break;
          end;
        var last := x1;
        if (li >= 0) and (li + 1 < table.Length) then last := table[li + 1][0];
        drive := TDrive.Make(input, (y1 - y0) * k).smooth(s(first), s(last)).offset(y0 * k);
      end;
    end
    else
      // offset + factor x, x in FlightGear's units = our value * unit
      drive := TDrive.Make(input, factor * unitV * k).offset(offset * k);
    var dv: Variant;
    asm @dv = @drive; end;
    d.drive := dv;
  end;
  result := d;
end;

function TLoader.loadAc(const path: String; const xf: TMat4): Variant;
begin
  result := callGet(get, path).then(function (text: Variant): Variant
    begin
      if IsNullish(text) then
      begin
        warn.push(path + ': fehlt');
        exit(JNull);
      end;
      var err := '';
      var ac := tryParseAc(JStr(text), err);
      if err <> '' then
      begin
        warn.push(path + ': ' + err);
        exit(JNull);
      end;
      var ai := ArrLen(acs);
      var ids := NewArr;
      var byName := NewMap;
      var first := ArrLen(objs);
      for var i := 0 to ArrLen(ac.objs) - 1 do
      begin
        objs.push(O(['ac', ai, 'idx', i, 'chain', NewArr]));
        ids.push(first + i);
        // a name stands for its object and everything under it
        var k: Variant := i;
        while not IsNullish(k) do
        begin
          var n := ac.objs[k].name;
          if Truthy(n) then
          begin
            if not Truthy(byName.has(n)) then byName.set(n, NewArr);
            byName.get(n).push(first + i);
          end;
          k := ac.objs[k].parent;
        end;
      end;
      var dir := '';
      if Truthy(Variant(path).includes('/')) then dir := JStr(Variant(path).slice(0, Integer(Variant(path).lastIndexOf('/')) + 1));
      acs.push(Arr([ac, dir, Variant(m4Mul(xf, AC_TO_FG))]));
      result := Arr([ids, byName]);
    end);
end;


function fgToBody(const v: TVec): TVec;
begin
  result := [v[1], v[2], v[0]];
end;

function srgbToLinear(c: Float): Float;
begin
  if c <= 0.04045 then result := c / 12.92 else result := Pow((c + 0.055) / 1.055, 2.4);
end;

// The transform of an animation at a value (degrees or metres), FlightGear frame.
function animMatrix(d: Variant; v: Float): TMat4;
begin
  var c := TVec(d.center);
  var ax := TVec(d.axis);
  if JStr(d.kind) = 'rotate' then exit(m4Mul(m4Mul(m4Translation(c), rotM(ax, v * D2R)), m4Translation([-c[0], -c[1], -c[2]])));
  if JStr(d.kind) = 'translate' then exit(m4Translation([ax[0] * v, ax[1] * v, ax[2] * v]));
  result := M4I;
end;

function linCurve: TCurve;
begin
  result := new TCurve;
  result.kind := 'lin';
end;

// An animation as one of our moving pieces: [anim, pivot, axis], body frame.
procedure toAnim(d: Variant; const origin: TVec; var an: TAnim; var pivot, axis: TVec);
begin
  var c := fgToBody(TVec(d.center));
  pivot := [c[0] + origin[0], c[1] + origin[1], c[2] + origin[2]];
  var ax := fgToBody(TVec(d.axis));
  var dr: TDrive := nil;
  if Truthy(d.drive) then asm @dr = (@d).drive; end;
  if JStr(d.kind) = 'rotate' then
  begin
    // (our drives are in radians already, except a rest angle)
    if not Assigned(dr) then dr := TDrive.Create(Input.Gear, 0, linCurve, JNum(d.rest) * D2R);
    an := Anim.hinge(dr);
    axis := ax;
    exit;
  end;
  if JStr(d.kind) = 'translate' then
  begin
    if not Assigned(dr) then dr := TDrive.Create(Input.Gear, 0, linCurve, JNum(d.rest));
    an := Anim.slide(dr, ax);
    axis := [1.0, 0.0, 0.0];
    exit;
  end;
  an := Anim.Fixed;
  axis := [1.0, 0.0, 0.0];
end;

function pieceOf(const name: String; mesh: TMesh; group: Integer; parent: Integer; const pivot, axis: TVec; an: TAnim; role: TRole; const vis: String; glass, nearEye: Boolean): TPiece;
begin
  result := new TPiece;
  result.name := name;
  result.mesh := mesh;
  result.group := group;
  result.parent := parent;
  result.pivot := pivot;
  result.axis := normalize(axis);
  result.anim := an;
  result.role := role;
  result.vis := vis;
  result.glass := glass;
  result.occluder := not glass;
  result.hotspot := JNull;
  var pv: Variant;
  asm @pv = @result; end;
  pv.nearEye := nearEye;
end;

function sameRole(a, b: TRole): Boolean;
begin
  result := (a.id = b.id) and SameValue(a.arg, b.arg);
end;

function asTex(v: Variant): Integer;
begin
  result := Round(JNum(v));
end;

function finishModel(ld: TLoader; fgm: Variant; const origin: TVec; texIds, images: Variant): Variant; forward;

function buildFgModel(fgm, files: Variant): Variant;
begin
  var get := files.get; var getBytes := files.getBytes; var decode := files.decode;
  var ld := TLoader.Create(get, fgm);
  result := ld.load(normPath(fgm.model), M4I, 0).then(function (x: Variant): Variant
    begin
      if ArrLen(ld.objs) = 0 then JSThrow('Sein Modell ' + JStr(fgm.model) + ' enthält nichts');
      var origin: TVec := [0.0, 0.0, 0.0];
      if Truthy(fgm.origin) then origin := TVec(fgm.origin);
      // Textures: every one the meshes use, in one array.
      var texIds := NewMap;
      var images := NewArr;
      var todo := NewArr;
      for var i := 0 to ArrLen(ld.objs) - 1 do
      begin
        var o := ld.objs[i];
        var acd := ld.acs[o.ac];
        var t := acd[0].objs[o.idx].texture;
        if not Truthy(t) then continue;
        var tt: String;
        asm @tt = String(@t).replace(/\\/g, '/'); end;
        var p := normPath(JStr(acd[1]) + tt);
        if IsNullish(p) or Truthy(texIds.has(p)) then continue;
        texIds.set(p, -2);
        todo.push(p);
      end;
      // (in the order the meshes use them, one after another)
      result := pSeq(ArrLen(todo), function (ti: Integer): Variant
        begin
          var p := JStr(todo[ti]);
          // (a missing .png is often there as .rgb, and the other way round)
          var stem: String;
          asm @stem = (@p).replace(/\.[^./]+$/, ''); end;
          var cands := Arr([p, stem + '.png', stem + '.rgb', stem + '.jpg', stem + '.rgba', stem + '.sgi']);
          var found: Variant := JNull;
          result := pSeq(ArrLen(cands), function (ci: Integer): Variant
            begin
              if Truthy(found) then exit(Undefined);
              var q := cands[ci];
              result := callGet(getBytes, q).then(function (bytes: Variant): Variant
                begin
                  if not Truthy(bytes) then exit(Undefined);
                  var sgi := readSgi(bytes);
                  if Truthy(sgi) then
                  begin
                    found := sgi;
                    exit(Undefined);
                  end;
                  var dp: Variant;
                  asm @dp = Promise.resolve().then(() => (@decode)(@bytes, @q)).catch(() => null); end;
                  result := dp.then(function (img: Variant): Variant
                    begin
                      if Truthy(img) then found := img;
                      result := Undefined;
                    end);
                end);
            end).then(function (z: Variant): Variant
            begin
              if Truthy(found) then
              begin
                texIds.set(p, ArrLen(images));
                images.push(found);
              end
              else
              begin
                ld.warn.push('Textur ' + p + ' nicht lesbar');
                texIds.set(p, -1);
              end;
              result := Undefined;
            end);
        end).then(function (z: Variant): Variant
        begin
          result := finishModel(ld, fgm, origin, texIds, images);
        end);
    end);
end;

function finishModel(ld: TLoader; fgm: Variant; const origin: TVec; texIds, images: Variant): Variant;
begin
  var ni := ArrLen(images);
  var size := 512;
  if ni = 0 then size := 4 else if ni <= 3 then size := 2048 else if ni <= 12 then size := 1024;
  var toBody := function (const v: TVec): TVec
    begin
      var b := fgToBody(v);
      result := [b[0] + origin[0], b[1] + origin[1], b[2] + origin[2]];
    end;
  // each object's chain of animations, innermost first
  for var i := 0 to ArrLen(ld.objs) - 1 do
  begin
    var ch := ld.objs[i].chain;
    asm (@ch).sort((a, b) => b[0][0] - a[0][0] || b[0][1] - a[0][1] || a[0][2] - b[0][2]); end;
  end;
  // Pieces: one per distinct chain of moving animations (outermost first)
  // and breakable group; the static ones are baked into the vertices.
  var pieces: TPieceArray := [];
  var nodeOf := NewMap;
  var span := Max(JNum(OrElse(fgm.span, 1)), 1);
  var lo: TVec := [Inf, Inf, Inf]; var hi: TVec := [-Inf, -Inf, -Inf];
  for var i := 0 to ArrLen(ld.objs) - 1 do
  begin
    var ob := ld.objs[i];
    var acd := ld.acs[ob.ac];
    var xf := TMat4(acd[2]);
    var vs := acd[0].objs[ob.idx].verts;
    for var k := 0 to ArrLen(vs) - 1 do
    begin
      var b := toBody(m4Point(xf, TVec(vs[k])));
      for var a := 0 to 2 do
      begin
        lo[a] := Min(lo[a], b[a]);
        hi[a] := Max(hi[a], b[a]);
      end;
    end;
  end;
  var len := Max(hi[2] - lo[2], 1);
  var triangles := 0;
  for var oi := 0 to ArrLen(ld.objs) - 1 do
  begin
    var ob := ld.objs[oi];
    var acd := ld.acs[ob.ac];
    var ac := acd[0]; var dir := JStr(acd[1]); var xf := TMat4(acd[2]);
    var a := ac.objs[ob.idx];
    if ArrLen(a.surfs) = 0 then continue;
    // hidden at rest (a select that is off): left out; a propeller select: its visibility
    var vis := Vis_Always;
    var hidden := false; var prop := false; var leg: Variant := JNull; var surface: Variant := JNull;
    var moving: TIntArray := [];
    var bake := M4I;
    for var ci := 0 to ArrLen(ob.chain) - 1 do
    begin
      var id := Round(JNum(ob.chain[ci][1]));
      var d := ld.anims[id];
      prop := prop or Truthy(d.prop);
      if IsNullish(leg) then leg := d.gearLeg;
      if IsNullish(surface) then surface := d.surface;
      if JStr(d.kind) = 'select' then
      begin
        if Truthy(d.vis) then vis := JStr(d.vis)
        else if not Truthy(d.shown) then hidden := true;
      end
      else if Truthy(d.drive) then moving.Add(id)
      else if (Abs(JNum(d.rest)) > 1e-6) and (moving.Length = 0) then bake := m4Mul(animMatrix(d, JNum(d.rest)), bake)
      else if Abs(JNum(d.rest)) > 1e-6 then moving.Add(id);
    end;
    if hidden then continue;
    var name := JStr(a.name).ToLower;
    if Truthy(Variant(name).includes('shadow')) or Truthy(Variant(name).includes('halo')) or Truthy(Variant(name).includes('light-cone')) or (name = 'lightcone') then continue;
    // vertices in our body frame
    var m := m4Mul(bake, xf);
    var bv: TVecArray := [];
    for var k := 0 to ArrLen(a.verts) - 1 do bv.Add(toBody(m4Point(m, TVec(a.verts[k]))));
    var cLo: TVec := [Inf, Inf, Inf]; var cHi: TVec := [-Inf, -Inf, -Inf];
    for var v in bv do
      for var k := 0 to 2 do
      begin
        cLo[k] := Min(cLo[k], v[k]);
        cHi[k] := Max(cHi[k], v[k]);
      end;
    var c: TVec := [(cLo[0] + cHi[0]) / 2, (cLo[1] + cHi[1]) / 2, (cLo[2] + cHi[2]) / 2];
    // The pilot's head round the eye point (FlightGear's near plane hides it): not drawn from the cockpit.
    var nearEye := false;
    if Truthy(fgm.eye) then
    begin
      var eye := TVec(fgm.eye);
      var around := true;
      for var k := 0 to 2 do if not ((eye[k] > cLo[k] - 0.08) and (eye[k] < cHi[k] + 0.08)) then around := false;
      var dc := Hypot3(c[0] - eye[0], c[1] - eye[1], c[2] - eye[2]);
      var diag := Hypot3(cHi[0] - cLo[0], cHi[1] - cLo[1], cHi[2] - cLo[2]);
      nearEye := (diag < 0.7) and (around or (dc < 0.25));
    end;
    var group: Integer;
    if prop or (vis <> Vis_Always) then group := G_PROP
    else if not IsNullish(leg) then group := G_GEAR
    else if (Abs(c[0]) > 0.16 * span) and (c[2] < hi[2] - 0.22 * len) then
    begin
      if c[0] < 0 then group := G_LWING else group := G_RWING;
    end
    else if c[2] > hi[2] - 0.22 * len then group := G_TAIL
    else group := G_FUSE;
    var tex := -1;
    if Truthy(a.texture) then
    begin
      var tt: String;
      var at := a.texture;
      asm @tt = String(@at).replace(/\\/g, '/'); end;
      var tp := normPath(dir + tt);
      if not IsNullish(tp) and Truthy(texIds.has(tp)) then tex := asTex(texIds.get(tp));
    end;
    // glass: a see-through material, or a propeller blur
    var solid := TMesh.Create;
    var glass := TMesh.Create;
    // smooth normals per vertex (for the smooth-shaded surfaces), kept within the crease angle
    var acc: TVecArray := [];
    for var k := 0 to bv.Length - 1 do acc.Add([0.0, 0.0, 0.0]);
    var faceN := function (refs: Variant): TVec
      begin
        var nn: TVec := [0.0, 0.0, 0.0];
        var nr := ArrLen(refs);
        for var i := 0 to nr - 1 do
        begin
          var ia := Round(JNum(refs[i][0])); var ib := Round(JNum(refs[(i + 1) mod nr][0]));
          var p: TVec := [0.0, 0.0, 0.0]; var q: TVec := [0.0, 0.0, 0.0];
          if (ia >= 0) and (ia < bv.Length) then p := bv[ia];
          if (ib >= 0) and (ib < bv.Length) then q := bv[ib];
          nn[0] := nn[0] + RT(p[1] - q[1]) * RT(p[2] + q[2]);
          nn[1] := nn[1] + RT(p[2] - q[2]) * RT(p[0] + q[0]);
          nn[2] := nn[2] + RT(p[0] - q[0]) * RT(p[1] + q[1]);
        end;
        var l := Hypot3(nn[0], nn[1], nn[2]);
        if l > 0 then result := [nn[0] / l, nn[1] / l, nn[2] / l] else result := [0.0, 0.0, 0.0];
      end;
    for var si := 0 to ArrLen(a.surfs) - 1 do
    begin
      var flags := Round(JNum(a.surfs[si][1])); var refs := a.surfs[si][2];
      if ((flags and $f) <> 0) or (ArrLen(refs) < 3) or ((flags and $10) = 0) then continue;
      var n := faceN(refs);
      for var ri := 0 to ArrLen(refs) - 1 do
      begin
        var ix := Round(JNum(refs[ri][0]));
        if (ix >= 0) and (ix < acc.Length) then
        begin
          var xx := acc[ix];
          xx[0] := xx[0] + n[0];
          xx[1] := xx[1] + n[1];
          xx[2] := xx[2] + n[2];
        end;
      end;
    end;
    var cosCrease := Cos(Min(Max(JNum(a.crease), 0), 180) * D2R);
    for var si := 0 to ArrLen(a.surfs) - 1 do
    begin
      var mi := a.surfs[si][0]; var flags := Round(JNum(a.surfs[si][1])); var refs := a.surfs[si][2];
      if ((flags and $f) <> 0) or (ArrLen(refs) < 3) then continue;
      var badRef := false;
      for var ri := 0 to ArrLen(refs) - 1 do
      begin
        var ix := JNum(refs[ri][0]);
        if (ix >= bv.Length) or (ix < 0) then badRef := true;
      end;
      if badRef then continue;
      var mt := ac.mats[mi];
      if not Truthy(mt) then mt := O(['rgb', V3(1, 1, 1), 'emis', V3(0, 0, 0), 'shi', 32, 'trans', 0]);
      var fn := faceN(refs);
      var seeThrough := (JNum(mt.trans) > 0.15) or (vis = Vis_FastProp);
      var mesh := solid;
      if seeThrough then mesh := glass;
      var col: TVec := [srgbToLinear(JNum(mt.rgb[0])), srgbToLinear(JNum(mt.rgb[1])), srgbToLinear(JNum(mt.rgb[2]))];
      var emis := Max(Max(JNum(mt.emis[0]), JNum(mt.emis[1])), JNum(mt.emis[2]));
      var rough := Min(Max(1 - Min(Max(JNum(mt.shi) / 128, 0), 1) * 0.75, 0.2), 1);
      var base := mesh.count;
      // (glass: its opacity in the alpha, where the solid surfaces keep their occlusion)
      var alpha: Float := 1;
      if seeThrough then alpha := Min(Max(1 - JNum(mt.trans), 0.02), 1);
      var texrep := TVec(a.texrep); var texoff := TVec(a.texoff);
      var emisK: Float := 0;
      if emis > 0.3 then emisK := 2;
      var pat := P_TEX;
      if seeThrough then pat := P_TEX_GLASS;
      for var ri := 0 to ArrLen(refs) - 1 do
      begin
        var r := refs[ri];
        var p := bv[Round(JNum(r[0]))];
        var nv := fn;
        if (flags and $10) <> 0 then
        begin
          var sv := acc[Round(JNum(r[0]))];
          var l := Hypot3(sv[0], sv[1], sv[2]);
          if l > 0 then
          begin
            var s: TVec := [sv[0] / l, sv[1] / l, sv[2] / l];
            if s[0] * fn[0] + s[1] * fn[1] + s[2] * fn[2] >= cosCrease then nv := s;
          end;
        end;
        mesh.pos.Add(p[0]); mesh.pos.Add(p[1]); mesh.pos.Add(p[2]);
        mesh.nrm.Add(nv[0]); mesh.nrm.Add(nv[1]); mesh.nrm.Add(nv[2]);
        mesh.col.Add(col[0]); mesh.col.Add(col[1]); mesh.col.Add(col[2]); mesh.col.Add(alpha);
        mesh.uv.Add(JNum(r[1]) * texrep[0] + texoff[0]);
        mesh.uv.Add(1 - RT(JNum(r[2]) * texrep[1] + texoff[1]));
        mesh.mat.Add(M_TEX); mesh.mat.Add(pat); mesh.mat.Add(rough + emisK); mesh.mat.Add(tex);
      end;
      for var k := 1 to ArrLen(refs) - 2 do
      begin
        mesh.idx.Add(base);
        mesh.idx.Add(base + k);
        mesh.idx.Add(base + k + 1);
        triangles := triangles + 1;
      end;
    end;
    // its piece: the chain of moving animations, outermost first
    var parent := -1;
    var key := '';
    for var mi := moving.Length - 1 downto 0 do
    begin
      var id := moving[mi];
      if key = '' then key := IntToStr(id) else key := key + ',' + IntToStr(id);
      var kk := key + '|' + IntToStr(group);
      if Truthy(nodeOf.has(kk)) then parent := Round(JNum(nodeOf.get(kk)))
      else
      begin
        var d := ld.anims[id];
        var an: TAnim; var pivot, axis: TVec;
        toAnim(d, origin, an, pivot, axis);
        var rl: TRole;
        if Truthy(d.prop) then rl := Role.Prop
        else if not IsNullish(d.gearLeg) then rl := Role.Gear(Round(JNum(d.gearLeg)))
        else if Truthy(d.surface) then asm @rl = (@d).surface; end
        else rl := Role.Other;
        pieces.Add(pieceOf('fg', TMesh.Create, group, parent, pivot, axis, an, rl, Vis_Always, false, false));
        parent := pieces.Length - 1;
        nodeOf.set(kk, parent);
      end;
    end;
    var rl: TRole;
    if prop or (vis <> Vis_Always) then rl := Role.Prop
    else if not IsNullish(leg) then rl := Role.Gear(Round(JNum(leg)))
    else if Truthy(surface) then asm @rl = @surface; end
    else rl := Role.Other;
    for var gi := 0 to 1 do
    begin
      var mesh := solid;
      var isGlass := gi = 1;
      if isGlass then mesh := glass;
      if mesh.idx.Length = 0 then continue;
      // merged into a piece with the same parent, group, glass and visibility
      var found := -1;
      for var pi := 0 to pieces.Length - 1 do
      begin
        var pc := pieces[pi];
        var pcv: Variant;
        asm @pcv = @pc; end;
        if (pc.name = 'fg mesh') and (pc.parent = parent) and (pc.group = group) and (pc.glass = isGlass) and (pc.vis = vis) and sameRole(pc.role, rl) and (Truthy(pcv.nearEye) = nearEye) then
        begin
          found := pi;
          break;
        end;
      end;
      if found >= 0 then pieces[found].mesh.append(mesh)
      else pieces.Add(pieceOf('fg mesh', mesh, group, parent, [0.0, 0.0, 0.0], [1.0, 0.0, 0.0], Anim.Fixed, rl, vis, isGlass, nearEye));
    end;
  end;
  // (parents come before their children: a node is made before anything under it)
  var model := TModel.finish(pieces);
  var mv: Variant;
  asm @mv = @model; end;
  result := O(['model', mv, 'images', images, 'size', size, 'warn', ld.warn, 'triangles', triangles]);
end;

end.
