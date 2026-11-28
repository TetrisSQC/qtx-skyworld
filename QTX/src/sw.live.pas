unit sw.live;

// 1:1 port of NativeJS/src/live.js
// Real air traffic (port of live.rs): the aircraft ADS-B receivers report
// around the player right now, from adsb.lol's open data (ODbL), read through
// proxy.php every few seconds. In between each one flies on along its reported
// track, speed and climb rate, and a new report blends in rather than making
// it jump. They are drawn with the airport traffic's models (the nearest of
// five sizes, sw.airfield.models) and carry their navigation lights.
//
// Pure (no GPU, no fetch): main fetches, render/airfield uploads what `draw`
// writes (instances in the props' layout PV, lights in LV, both relative to
// the camera). Reports and planes are JS objects (the renderer reads them).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.geo, sw.airfield.models, sw.airfield.traffic, sw.airfield.field;

const
  // how far round the player to ask (NM), and how often (s)
  RADIUS_NM = 60;
  PERIOD = 5;
  // drawn up to this far from the camera (m), lights nearer
  DRAW_DIST = 60000;
  // PERIOD under the name main imports it as (several units have a PERIOD: the last used one wins)
  LIVE_PERIOD = PERIOD;

type
  TLiveTraffic = class
  public
    // [{hex, call, ty, size, fix, vel, at (s), off, seen (s), pos, fwd, altFt, gsKt, vsFpm, body, fin}]
    planes: Variant;
    error: String;
    constructor Create;
    procedure clear;
    // New reports, received at `now` (s, performance clock).
    procedure take(reports: Variant; now: Float);
    // Fly them on to `now` (s); dt the time since the last step (s).
    procedure step(now, dt: Float);
    // Instances and lights relative to the camera: out = {byMesh: Map(mesh ->
    // [PV floats...]), lights: [LV floats...]}, both emptied first.
    function draw(const cam: TVec; &out: Variant): Variant;
  end;

// Which of the five traffic models looks most like it (JS `sizeOf`, a reserved name): 0 light single,
// 1 business jet, 2 regional, 3 narrow-body, 4 wide-body.
function sizeOfType(const ty, cat: String): Integer;
// adsb.lol's answer as reports: {hex, call, ty, size, lat, lon, altM, gs (m/s),
// trk (deg), vs (m/s), age (s)}; aircraft on the ground left out
function parseAdsb(j: Variant): Variant;

implementation

const
  // an aircraft no longer reported is dropped after this long (s); flown on past its last report at most this long
  FORGET = 20;
  COAST = 25;
  LIGHT_DIST = 20000;
  MAX_LIGHTS = 256;

function sizeOfType(const ty, cat: String): Integer;
begin
  var WIDE: TStrArray := ['A30', 'A31', 'A33', 'A34', 'A35', 'A38', 'B74', 'B76', 'B77', 'B78', 'MD11', 'DC10', 'IL96', 'A124', 'A225', 'C5M', 'KC10'];
  var NARROW: TStrArray := ['A318', 'A319', 'A32', 'A20N', 'A21N', 'A19N', 'B73', 'B37M', 'B38M', 'B39M', 'B3XM', 'B75', 'BCS', 'MD8', 'MD9', 'B71', 'C919', 'T204', 'SU95'];
  var REGIONAL: TStrArray := ['E1', 'E2', 'E7', 'CRJ', 'AT4', 'AT7', 'DH8', 'SF34', 'SB20', 'F70', 'F100', 'RJ', 'B46', 'J328', 'D328'];
  var BIZ: TStrArray := ['C25', 'C5', 'C6', 'C7', 'CL30', 'CL35', 'CL60', 'GLF', 'GL5', 'GL7', 'GLEX', 'FA', 'LJ', 'E50', 'E55', 'PC24', 'H25', 'HDJT', 'PRM', 'SF50', 'BE40', 'G150', 'G280'];
  var has := function (const l: TStrArray): Boolean
    begin
      for var p in l do if ty.StartsWith(p) then exit(true);
      result := false;
    end;
  // (narrow-bodies first: "A318"/"A319" are listed whole so the A310 and A300 fall through to the wide-bodies)
  if has(NARROW) then exit(3);
  if has(WIDE) then exit(4);
  if has(REGIONAL) then exit(2);
  if has(BIZ) then exit(1);
  if cat = 'A5' then result := 4
  else if (cat = 'A3') or (cat = 'A4') then result := 3
  else if cat = 'A2' then result := 1
  else result := 0;
end;

function numK(a: Variant; const k: String): Variant;
begin
  var v := a[k];
  asm @result = (typeof @v === 'number' && Number.isFinite(@v)) ? @v : null; end;
end;

function textK(a: Variant; const k: String): Variant;
begin
  var v := a[k];
  asm @result = (typeof @v === "string" && (@v).trim()) ? (@v).trim() : null; end;
end;

function parseAdsb(j: Variant): Variant;
begin
  var ac: Variant := NewArr;
  if Truthy(j) and IsArrayJS(j.ac) then ac := j.ac;
  var &out := NewArr;
  for var i := 0 to ArrLen(ac) - 1 do
  begin
    var a := ac[i];
    if (not Truthy(a)) or SameValue(a.alt_baro, 'ground') then continue;
    var hex := textK(a, 'hex');
    var lat := numK(a, 'lat'); var lon := numK(a, 'lon');
    var alt := Coalesce(numK(a, 'alt_geom'), numK(a, 'alt_baro'));
    if (not Truthy(hex)) or IsNullish(lat) or IsNullish(lon) or IsNullish(alt) then continue;
    var ty := JStr(OrElse(textK(a, 't'), ''));
    var r := NewObj;
    r.hex := hex;
    r.call := OrElse(OrElse(textK(a, 'flight'), textK(a, 'r')), hex.toUpperCase());
    r.ty := ty;
    r.size := sizeOfType(ty, JStr(OrElse(textK(a, 'category'), '')));
    r.lat := lat;
    r.lon := lon;
    r.altM := JNum(alt) / 3.28084;
    r.gs := JNum(Coalesce(numK(a, 'gs'), 0)) / 1.94384;
    r.trk := Coalesce(Coalesce(numK(a, 'track'), numK(a, 'true_heading')), 0);
    r.vs := JNum(Coalesce(Coalesce(numK(a, 'geom_rate'), numK(a, 'baro_rate')), 0)) / 196.85;
    r.age := Coalesce(numK(a, 'seen_pos'), 0);
    &out.push(r);
  end;
  result := &out;
end;

function norm(const v: TVec): TVec;
begin
  var l := Hypot3(v[0], v[1], v[2]);
  if l > 1e-12 then result := [v[0] / l, v[1] / l, v[2] / l] else result := [0.0, 0.0, 0.0];
end;

function crossL(const a, b: TVec): TVec;
begin
  result := [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
end;

function hyp(v: Variant): Float;
begin
  result := Hypot3(JNum(v[0]), JNum(v[1]), JNum(v[2]));
end;

{ TLiveTraffic }

constructor TLiveTraffic.Create;
begin
  planes := NewArr;
  error := '';
end;

procedure TLiveTraffic.clear;
begin
  planes := NewArr;
end;

procedure TLiveTraffic.take(reports: Variant; now: Float);
begin
  for var ri := 0 to ArrLen(reports) - 1 do
  begin
    var r := reports[ri];
    var at := now - Min(Max(JNum(r.age), 0), 60);
    var fix := llaToPos((JNum(r.lat) * PI) / 180, (JNum(r.lon) * PI) / 180, JNum(r.altM));
    var en := enu(fix);
    var e := en[0]; var n := en[1]; var u := en[2];
    var trk := JNum(r.trk);
    var s := Sin((trk * PI) / 180); var c := Cos((trk * PI) / 180);
    var gs := JNum(r.gs); var vs := JNum(r.vs);
    var vel: TVec := [];
    for var i := 0 to 2 do vel.Add((e[i] * s + n[i] * c) * gs + u[i] * vs);
    var k := Min(now - at, COAST);
    var predicted: TVec := [];
    for var i := 0 to 2 do predicted.Add(fix[i] + vel[i] * k);
    var p: Variant := Undefined;
    for var i := 0 to ArrLen(planes) - 1 do
      if SameValue(planes[i].hex, r.hex) then
      begin
        p := planes[i];
        break;
      end;
    var altM := JNum(r.altM);
    if Truthy(p) then
    begin
      // what is left of the jump to the new report, faded out
      var pp := TVec(p.pos);
      var jump: TVec := [pp[0] - predicted[0], pp[1] - predicted[1], pp[2] - predicted[2]];
      if Hypot3(jump[0], jump[1], jump[2]) < 3000 then p.off := jump else p.off := Arr([0, 0, 0]);
      p.fix := fix; p.vel := vel; p.at := at; p.seen := now; p.call := r.call; p.ty := r.ty; p.size := r.size;
      p.altFt := altM * 3.28084; p.gsKt := gs * 1.94384; p.vsFpm := vs * 196.85;
    end else
    begin
      var h := ToU32(2166136261);
      var hex := JStr(r.hex);
      var cps: Variant;
      asm @cps = [...@hex].map((ch) => ch.charCodeAt(0)); end;
      // (charCodeAt per UTF-16 unit, as the JS loop: hex codes are ASCII)
      for var i := 0 to ArrLen(cps) - 1 do h := ToU32(Imul(h xor Integer(cps[i]), 16777619));
      var q := NewObj;
      q.hex := r.hex; q.call := r.call; q.ty := r.ty; q.size := r.size; q.fix := fix; q.vel := vel; q.at := at;
      q.off := Arr([0, 0, 0]); q.seen := now; q.pos := predicted;
      if Hypot3(vel[0], vel[1], vel[2]) > 1 then q.fwd := norm(vel) else q.fwd := n;
      q.altFt := altM * 3.28084; q.gsKt := gs * 1.94384; q.vsFpm := vs * 196.85;
      q.body := h mod BODY.Length;
      q.fin := Shr32(h, 8) mod FIN.Length;
      planes.push(q);
    end;
  end;
end;

procedure TLiveTraffic.step(now, dt: Float);
begin
  var kept := NewArr;
  for var i := 0 to ArrLen(planes) - 1 do if now - JNum(planes[i].seen) < FORGET then kept.push(planes[i]);
  planes := kept;
  var fade := Exp(-dt / 1.5); var turn := Min(dt * 1.5, 1);
  for var pi_ := 0 to ArrLen(planes) - 1 do
  begin
    var p := planes[pi_];
    var off := TVec(p.off);
    var no: TVec := [off[0] * fade, off[1] * fade, off[2] * fade];
    p.off := no;
    var k := Min(now - JNum(p.at), COAST);
    var fix := TVec(p.fix); var vel := TVec(p.vel);
    var np: TVec := [fix[0] + vel[0] * k + no[0], fix[1] + vel[1] * k + no[1], fix[2] + vel[2] * k + no[2]];
    p.pos := np;
    if Hypot3(vel[0], vel[1], vel[2]) > 5 then
    begin
      var v := norm(vel);
      var fw := TVec(p.fwd);
      p.fwd := norm([fw[0] + (v[0] - fw[0]) * turn, fw[1] + (v[1] - fw[1]) * turn, fw[2] + (v[2] - fw[2]) * turn]);
    end;
  end;
end;

function TLiveTraffic.draw(const cam: TVec; &out: Variant): Variant;
begin
  var bm := &out.byMesh;
  asm for (const l of (@bm).values()) l.length = 0; end;
  var lights := &out.lights;
  lights.length := 0;
  var push := procedure (mesh: Integer; const o, x, y, z, t: TVec)
    begin
      var l := bm.get(mesh);
      if not Truthy(l) then
      begin
        l := NewArr;
        bm.set(mesh, l);
      end;
      l.push(o[0], o[1], o[2], mesh, x[0], x[1], x[2], t[0], y[0], y[1], y[2], t[1], z[0], z[1], z[2], t[2]);
    end;
  var types := TYPES;
  for var i := 0 to ArrLen(planes) - 1 do
  begin
    var p := planes[i];
    var pp := TVec(p.pos);
    var o: TVec := [pp[0] - cam[0], pp[1] - cam[1], pp[2] - cam[2]];
    var d := Hypot3(o[0], o[1], o[2]);
    if d > DRAW_DIST then continue;
    var up := norm(pp); var fwd := TVec(p.fwd);
    var f := fwd[0] * up[0] + fwd[1] * up[1] + fwd[2] * up[2];
    var upv := norm([up[0] - fwd[0] * f, up[1] - fwd[1] * f, up[2] - fwd[2] * f]);
    if (upv[0] = 0) and (upv[1] = 0) and (upv[2] = 0) then continue;
    var x := crossL(fwd, upv); var y := upv; var z: TVec := [-fwd[0], -fwd[1], -fwd[2]];
    var size := Integer(p.size);
    var base := M_BODY + 3 * size;
    push(base, o, x, y, z, BODY[Integer(p.body)]);
    push(base + 1, o, x, y, z, FIN[Integer(p.fin)]);
    var altFt := JNum(p.altFt);
    if (altFt < 2500) or ((altFt < 5000) and (JNum(p.vsFpm) < -300)) then push(base + 2, o, x, y, z, [0.5, 0.5, 0.5]);
    if d > LIGHT_DIST then continue;
    var ty := types[size];
    var tip := TVec(ty.tip); var tail := TVec(ty.tail);
    var lamp := procedure (const q: TVec; inten: Float; const col, fx: TVec)
      begin
        if ArrLen(lights) >= MAX_LIGHTS * LV then exit;
        lights.push(
          o[0] + x[0] * q[0] + y[0] * q[1] - z[0] * q[2], o[1] + x[1] * q[0] + y[1] * q[1] - z[1] * q[2], o[2] + x[2] * q[0] + y[2] * q[1] - z[2] * q[2], inten,
          0, 0, 0, 0, col[0] / 255, col[1] / 255, col[2] / 255, 0, fx[0], fx[1], fx[2], fx[3]);
      end;
    var steady: TVec := [0.0, 0.0, 255.0, 1.0];
    var ph := (i * 53) mod 255;
    lamp([-tip[0], tip[1], -tip[2]], 40, L_RED, steady);
    lamp([tip[0], tip[1], -tip[2]], 40, L_GREEN, steady);
    lamp([0.0, tail[1] * 0.35, -tail[2]], 25, L_WHITE, steady);
    lamp([0.0, JNum(ty.cy) + JNum(ty.rf) + 0.1, 0], 120, L_RED, [12.0, ph, 25, 1]);
    for var sd := 0 to 1 do
    begin
      var sx := 2 * sd - 1;
      lamp([sx * tip[0], tip[1], -tip[2]], 1600, L_STROBE, [11.0, (ph + 60) mod 256, 7, 1]);
    end;
  end;
  result := &out;
end;

end.
