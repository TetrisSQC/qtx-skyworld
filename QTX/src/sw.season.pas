unit sw.season;

// 1:1 port of NativeJS/src/season.js
// The season on the vegetation (port of src/season.rs): how far the broadleaf
// trees have turned (fresh in spring, coloured in autumn) and how dormant the
// plants are, from the latitude and the day of the year. The tropics hardly
// change; the southern hemisphere runs half a year behind. Passed to the
// shaders in Globals.season.xy (render/shaders.js season_leaf, season_ground).

interface

uses
  qtx.sysutils, sw.js, sw.math;

// [turn, dormant]: turn -1 fresh spring green .. 0 summer .. 1 full autumn
// colour; dormant 0 growing .. 1 bare and brown. lat in degrees, doy 0 = 1 Jan.
function seasonAt(lat, doy: Float): TVec;

implementation

function smooth(a, b, x: Float): Float;
begin
  var t := Min(Max((x - a) / (b - a), 0), 1);
  result := t * t * (3 - 2 * t);
end;

function seasonAt(lat, doy: Float): TVec;
begin
  // how strong the seasons are: none near the equator, full by mid latitudes
  var k := smooth(20, 38, Abs(lat));
  if k <= 0 then
  begin
    result := [0.0, 0.0];
    exit;
  end;
  // the north's calendar; the south's is half a year on
  var d: Float;
  if lat < 0 then d := RemEuclid(doy + 182.5, 365) else d := RemEuclid(doy, 365);
  // further north the autumn comes earlier and the spring later (days per degree past 45)
  var shift := Min(Max(Abs(lat) - 45, -15), 20) * 1.2;
  var spring := 115 + shift;
  var autumn := 288 - shift;
  // spring: dormancy lifts over a month, then a few weeks of fresh green
  var wake := smooth(spring - 30, spring + 5, d);
  var fresh := smooth(spring - 15, spring, d) * (1 - smooth(spring + 10, spring + 45, d));
  // autumn: colour builds to its peak, then the leaves fall and it all goes dormant
  var colour := smooth(autumn - 35, autumn, d) * (1 - smooth(autumn + 18, autumn + 40, d) * 0.6);
  var sleep := smooth(autumn + 12, autumn + 42, d);
  var dormant, turn: Float;
  if d < 200 then dormant := 1 - wake else dormant := sleep;
  if d < 200 then turn := -fresh else turn := colour * (1 - sleep * 0.7);
  result := [turn * k, dormant * k];
end;

end.
