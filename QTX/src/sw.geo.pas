unit sw.geo;

// 1:1 port of NativeJS/src/geo.js (itself a port of src/geo.rs).
// The world is a sphere of mean Earth radius; positions are float64 arrays in
// a planet-fixed frame (x through lat 0 / lon 0, z through the north pole).
// Angles in radians.

interface

uses
  qtx.sysutils,
  sw.math;

const
  R = 6371008.8;

type
  TEnu = array of TVec; // [east, north, up]

  TTileId = class;
  TTileIdArray = array of TTileId;

  TTileAncestor = record
    tile:  TTileId;
    ox:    Float;
    oy:    Float;
    scale: Float;
  end;

  TTileId = class
  public
    z, x, y: Integer;
    constructor Create(az, ax, ay: Integer);
    function key: String;
    function children: TTileIdArray;
    function ancestor(az: Integer): TTileAncestor;
    class function at(lat, lon: Float; az: Integer): TTileId;
    class function atMerc(mx, my: Float; az: Integer): TTileId;
    function frac(lat, lon: Float): TVec;
    function latLon(u, v: Float): TVec;
    function widthM: Float;
  end;

function llaToPos(lat, lon, h: Float): TVec;
function posToLla(const p: TVec): TVec;
function enu(const p: TVec): TEnu;
function mercYToLat(y: Float): Float;
function latToMercY(lat: Float): Float;
function lonToMercX(lon: Float): Float;

implementation

function sinhF(x: Float): Float;
begin
  asm @result = Math.sinh(@x); end;
end;

function asinhF(x: Float): Float;
begin
  asm @result = Math.asinh(@x); end;
end;

function remEuclid(a, b: Float): Float;
begin
  asm @result = ((@a % @b) + @b) % @b; end;
end;

function pow2(n: Integer): Float;
begin
  asm @result = 2 ** @n; end;
end;

function llaToPos(lat, lon, h: Float): TVec;
begin
  var cl := Cos(lat); var sl := Sin(lat); var co := Cos(lon); var so := Sin(lon);
  var rr := R + h;
  result := [cl * co * rr, cl * so * rr, sl * rr];
end;

function posToLla(const p: TVec): TVec;
begin
  var rr := vlength(p);
  result := [ArcSin(Max(-1, Min(1, p[2] / rr))), ArcTan2(p[1], p[0]), rr - R];
end;

function enu(const p: TVec): TEnu;
begin
  var up := normalize(p);
  var east := cross([0.0, 0.0, 1.0], up);
  if lengthSq(east) < 1e-12 then east := [0.0, 1.0, 0.0];
  east := normalize(east);
  result := [east, cross(up, east), up];
end;

function mercYToLat(y: Float): Float;
begin
  result := ArcTan(sinhF(PI * (1 - 2 * y)));
end;

function latToMercY(lat: Float): Float;
begin
  var l := Max(-1.4844, Min(1.4844, lat));
  result := (1 - asinhF(Tan(l)) / PI) * 0.5;
end;

function lonToMercX(lon: Float): Float;
begin
  result := (lon + PI) / (2 * PI);
end;

//#############################################################################
// TTileId
//#############################################################################

constructor TTileId.Create(az, ax, ay: Integer);
begin
  inherited Create;
  z := az;
  x := ax;
  y := ay;
end;

function TTileId.key: String;
begin
  result := IntToStr(z) + '/' + IntToStr(x) + '/' + IntToStr(y);
end;

function TTileId.children: TTileIdArray;
begin
  var cz := z + 1; var cx := x * 2; var cy := y * 2;
  result := [TTileId.Create(cz, cx, cy), TTileId.Create(cz, cx + 1, cy),
             TTileId.Create(cz, cx, cy + 1), TTileId.Create(cz, cx + 1, cy + 1)];
end;

function TTileId.ancestor(az: Integer): TTileAncestor;
begin
  if z <= az then
  begin
    result.tile := self; result.ox := 0; result.oy := 0; result.scale := 1;
    exit;
  end;
  var n := Round(pow2(z - az));
  var a := TTileId.Create(az, Floor(x / n), Floor(y / n));
  result.tile := a;
  result.ox := (x - a.x * n) / n;
  result.oy := (y - a.y * n) / n;
  result.scale := 1 / n;
end;

class function TTileId.at(lat, lon: Float; az: Integer): TTileId;
begin
  result := TTileId.atMerc(remEuclid(lonToMercX(lon), 1), latToMercY(lat), az);
end;

class function TTileId.atMerc(mx, my: Float; az: Integer): TTileId;
begin
  var n := Round(pow2(az));
  var tx := Min(Floor(mx * n), n - 1);
  var ty := Max(0, Min(Floor(my * n), n - 1));
  result := TTileId.Create(az, tx, ty);
end;

function TTileId.frac(lat, lon: Float): TVec;
begin
  var n := pow2(z);
  result := [remEuclid(lonToMercX(lon), 1) * n - x, latToMercY(lat) * n - y];
end;

function TTileId.latLon(u, v: Float): TVec;
begin
  var n := pow2(z);
  var my := (y + v) / n;
  var lat: Float;
  if my <= 1e-9 then lat := PI / 2
  else if my >= 1 - 1e-9 then lat := -PI / 2
  else lat := mercYToLat(my);
  result := [lat, ((x + u) / n) * 2 * PI - PI];
end;

function TTileId.widthM: Float;
begin
  var lat := latLon(0.5, 0.5)[0];
  result := (2 * PI * R * Max(Cos(lat), 0.02)) / pow2(z);
end;

end.
