unit sw.water.snow;

// 1:1 port of NativeJS/src/water/snow.js
// Snow lying on the ground, level 1 (port of src/snow.rs): a seasonal snow
// line from a small climatology by latitude and day of the year, kept within
// reach of the freezing level when the weather gives one. The terrain shader
// (sw.render.shaders TERRAIN_WATER `snow_cover`) lays the snow on each pixel
// from its height above that line, its slope and the way it faces. Keep
// `cover` here and the shader the same.
//
// Names: the unit prefix keeps these apart from sw.weather's (snowLine,
// freezingLevel, smoothstep exist there too): callers use the `water`-prefixed
// names below (JS name in the comment).

interface

uses
  qtx.sysutils, sw.js, sw.math;

const
  BAND = 400;
  ASPECT = 500;

function HOLD_COS: Float;
function SLIDE_COS: Float;
// smoothstep
function waterSmoothstep(a, b, x: Float): Float;
// season: how far into the warm season (0 deepest winter, 1 least snow) the north is on day doy (0 = Jan 1)
function waterSeason(doy: Float): Float;
// climateLine: climatological snow line (m) at latitude lat (deg, + north) on day doy
function waterClimateLine(lat, doy: Float): Float;
// freezingLevel: freezing level (m) from a temperature (deg C) measured at a height (m)
function waterFreezingLevel(tempC, elevM: Float): Float;
// snowLine: snow line (m) for mode 'auto' | 'off' | 'always'; null = no snow
function waterSnowLine(const mode: String; lat, doy: Float; freezing: Variant): Variant;
// cover: snow cover 0..1 at height alt for a snow line (same as the shader)
function waterCover(alt, cosSlope, poleward, line: Float): Float;
// dayOfYear: day of the year (0 = Jan 1) of a Date (a JS Date; undefined: now)
function waterDayOfYear(date: Variant): Float;
// snowGlobals: what the shader gets: [snow line at the camera (m), its change
// northwards (m per m), pole sign (+1 north), amount 0..1 (0 = no snow)].
function waterSnowGlobals(const mode: String; lat, doy: Float; freezing: Variant; amount: Float = 1): TVec;

implementation

const
  ALWAYS_LINE = -1000;
  MELT_REACH = 1200;
  FALL_REACH = 500;
  DEEPEST = 50;
  LEAST = 245;

function HOLD_COS: Float; begin result := 0.866; end;
function SLIDE_COS: Float; begin result := 0.5; end;
function LAPSE: Float; begin result := 0.0065; end;

// latitude (deg from the equator), snow line in the depth of winter and at the end of summer (m)
function CLIMATE_T: array of TVec;
begin
  result := [V3(0, 4700, 4900), V3(15, 4700, 5000), V3(25, 3800, 5100), V3(32, 2200, 4800), V3(40, 1200, 3900), V3(46, 700, 3100),
    V3(50, 400, 2700), V3(55, 150, 2000), V3(62, -200, 1400), V3(70, -400, 800), V3(80, -500, 300), V3(90, -500, 0)];
end;

function waterSmoothstep(a, b, x: Float): Float;
begin
  var t := Max(0, Min(1, (x - a) / (b - a)));
  result := t * t * (3 - 2 * t);
end;

function climate(absLat: Float): TVec;
begin
  var a := Max(0, Min(90, absLat));
  var cl := CLIMATE_T;
  for var i := 0 to cl.Length - 2 do
  begin
    var l0 := cl[i][0]; var w0 := cl[i][1]; var s0 := cl[i][2];
    var l1 := cl[i + 1][0]; var w1 := cl[i + 1][1]; var s1 := cl[i + 1][2];
    if a <= l1 then
    begin
      var t := (a - l0) / (l1 - l0);
      exit([w0 + (w1 - w0) * t, s0 + (s1 - s0) * t]);
    end;
  end;
  result := [cl[11][1], cl[11][2]];
end;

function waterSeason(doy: Float): Float;
begin
  var d := FMod(FMod(doy, 365) + 365, 365);
  var melt := LEAST - DEEPEST;
  if (d >= DEEPEST) and (d <= LEAST) then exit(0.5 - 0.5 * Cos((PI * (d - DEEPEST)) / melt));
  var since := FMod(FMod(d - LEAST, 365) + 365, 365);
  result := 0.5 + 0.5 * Cos((PI * since) / (365 - melt));
end;

function waterClimateLine(lat, doy: Float): Float;
begin
  var ws := climate(Abs(lat));
  var s: Float;
  if lat < 0 then s := waterSeason(doy + 182.5) else s := waterSeason(doy);
  result := ws[0] + (ws[1] - ws[0]) * s;
end;

function waterFreezingLevel(tempC, elevM: Float): Float;
begin
  result := elevM + tempC / LAPSE;
end;

function waterSnowLine(const mode: String; lat, doy: Float; freezing: Variant): Variant;
begin
  if mode = 'off' then exit(JNull);
  if mode = 'always' then exit(ALWAYS_LINE);
  var c := waterClimateLine(lat, doy);
  if IsNullish(freezing) then result := c
  else result := Max(JNum(freezing) - MELT_REACH, Min(JNum(freezing) + FALL_REACH, c));
end;

function waterCover(alt, cosSlope, poleward, line: Float): Float;
begin
  var z := alt - line + ASPECT * poleward;
  result := waterSmoothstep(-0.5 * BAND, 0.5 * BAND, z) * waterSmoothstep(SLIDE_COS, HOLD_COS, cosSlope);
end;

function waterDayOfYear(date: Variant): Float;
begin
  asm
    var d = (@date === undefined) ? new Date() : @date;
    @result = (d.getTime() - Date.UTC(d.getUTCFullYear(), 0, 1)) / 86400000;
  end;
end;

function waterSnowGlobals(const mode: String; lat, doy: Float; freezing: Variant; amount: Float = 1): TVec;
begin
  var line := waterSnowLine(mode, lat, doy, freezing);
  if IsNullish(line) or (amount <= 0) then exit([0.0, 0.0, 1.0, 0.0]);
  var grad: Float := 0;
  if mode = 'auto' then
  begin
    var d := 0.1;
    var n := JNum(waterSnowLine(mode, Min(lat + d, 90), doy, freezing));
    var s := JNum(waterSnowLine(mode, Max(lat - d, -90), doy, freezing));
    grad := (n - s) / (2 * d * 111195);
  end;
  var pole: Float := 1;
  if lat < 0 then pole := -1;
  result := [JNum(line), grad, pole, amount];
end;

end.
