unit sw.flightsave;

// 1:1 port of NativeJS/src/flightsave.js
// Saved flights (port of src/flightsave.rs): where the aircraft is and how it
// is set up, the time and the weather, kept in this browser (localStorage).
// A flight loads back where it was, in the air or on the ground.
// Saved flights are JS objects (they go through JSON).

interface

uses
  qtx.sysutils, sw.js, sw.math, sw.aircraft.spec, sw.plane, sw.weather;

// every saved flight, the latest first
function listFlights(store: Variant): Variant; overload;
function listFlights: Variant; overload;
// keep a flight (one of the same name is replaced); false if the browser would not store it
function writeFlight(s, store: Variant): Boolean; overload;
function writeFlight(s: Variant): Boolean; overload;
procedure deleteFlight(const name: String; store: Variant); overload;
procedure deleteFlight(const name: String); overload;
// The flight as it is now (flightsave.rs snapshot).
function snapshot(const name: String; p: TPlane; aircraft: Variant; groundH, tod: Variant; w: TWeather): Variant;
// Put a saved flight's set-up on an aircraft; with keepPose its position and attitude stay.
procedure applySaved(p: TPlane; s: Variant; keepPose: Boolean = false);

implementation

const
  KEY = 'sw-flights';
  MAX_FLIGHTS = 30;

function storeOf: Variant;
begin
  asm @result = globalThis.localStorage; end;
end;

function listFlights(store: Variant): Variant;
begin
  try
    var raw := Undefined;
    if not IsNullish(store) then raw := store.getItem(KEY);
    var a := JsonParse(JStr(OrElse(raw, '[]')));
    if IsArrayJS(a) then
    begin
      asm (@a).sort((x, y) => y.unix - x.unix); end;
      result := a;
    end
    else result := NewArr;
  except
    result := NewArr;
  end;
end;

function listFlights: Variant;
begin
  result := listFlights(storeOf);
end;

function writeFlight(s, store: Variant): Boolean;
begin
  var all := listFlights(store);
  var nm := s.name;
  asm @all = (@all).filter((f) => f.name !== @nm); end;
  all.unshift(s);
  try
    store.setItem(KEY, JsonStringify(all.slice(0, MAX_FLIGHTS)));
    result := true;
  except
    result := false;
  end;
end;

function writeFlight(s: Variant): Boolean;
begin
  result := writeFlight(s, storeOf);
end;

procedure deleteFlight(const name: String; store: Variant);
begin
  try
    var all := listFlights(store);
    asm @all = (@all).filter((f) => f.name !== @name); end;
    store.setItem(KEY, JsonStringify(all));
  except
    // nothing kept
  end;
end;

procedure deleteFlight(const name: String);
begin
  deleteFlight(name, storeOf);
end;

function cp(const v: TVec): Variant;
begin
  result := NewArr;
  for var x in v do result.push(x);
end;

function vcp(v: Variant): TVec;
begin
  result := [];
  for var i := 0 to ArrLen(v) - 1 do result.Add(Float(v[i]));
end;

function snapshot(const name: String; p: TPlane; aircraft: Variant; groundH, tod: Variant; w: TWeather): Variant;
begin
  result := O(['name', name, 'unix', DateNow, 'aircraft', aircraft,
    'pos', cp(p.pos), 'vel', cp(p.vel), 'rot', cp(p.rot), 'omega', cp(p.omega),
    'onGround', p.onGround, 'groundH', groundH]);
  result.fuel := p.fuel;
  result.payload := p.payload;
  result.throttle := p.throttle;
  result.flapSet := p.flapSet;
  result.gearDown := p.gearDown;
  result.running := p.running;
  result.ignition := p.ignition;
  result.master := Truthy(p.sys.elec.master);
  result.mixture := p.mixture;
  result.parkingBrake := p.parkingBrake;
  result.landingLights := p.landingLights;
  result.tod := tod;
  result.doy := w.doy;
  result.weather := O(['preset', Coalesce(w.presetName, JNull), 'clouds', w.clouds, 'windSpeed', w.windSpeed, 'windFrom', w.windFrom,
    'haze', w.haze, 'rainSet', Coalesce(w.rainSet, JNull)]);
end;

procedure applySaved(p: TPlane; s: Variant; keepPose: Boolean = false);
begin
  if not keepPose then
  begin
    p.pos := vcp(s.pos);
    p.vel := vcp(s.vel);
    p.rot := vcp(s.rot);
    p.omega := vcp(s.omega);
    p.onGround := s.onGround;
  end;
  p.fuel := s.fuel;
  p.payload := s.payload;
  p.throttle := s.throttle;
  p.flapSet := s.flapSet;
  p.flaps := flapFrac(p.spec, s.flapSet);
  p.gearDown := s.gearDown;
  if Truthy(s.gearDown) then p.gear := 1 else p.gear := 0;
  p.running := s.running;
  p.ignition := s.ignition;
  if p.sys.elec <> nil then p.sys.elec.master := s.master;
  p.mixture := s.mixture;
  p.parkingBrake := s.parkingBrake;
  p.landingLights := s.landingLights;
end;

end.
