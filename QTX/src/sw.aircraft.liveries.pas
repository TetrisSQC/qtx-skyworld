unit sw.aircraft.liveries;

// 1:1 port of NativeJS/src/aircraft/liveries.js
// Paint schemes per aircraft, linear RGB. All are fictional,
// period-inspired schemes, not factory liveries.

interface

uses
  qtx.sysutils, sw.js;

function C172_LIVERIES: Variant;
function DR400_LIVERIES: Variant;
function B747_LIVERIES: Variant;
function FA18_LIVERIES: Variant;
// the schemes of an aircraft (hangar id) and the one a new session starts with
function LIVERIES: Variant;
function DEFAULT_LIVERY: String;
// the schemes for an aircraft id ('c172' for anything without its own): { list, def }
function liveriesOf(aircraft: String): Variant;
// The shader's livery vec4s for a scheme of an aircraft (Float32Array).
function liveryUniform(id: String; aircraft: String = 'c172'): Variant;
// the titles a scheme paints on the aircraft ('' for none)
function liveryTitle(id: String; aircraft: String = 'c172'): String;
// a linear colour as a CSS colour (for the picker's swatches)
function cssColour(c: Variant): String;

implementation

var
  FLiveries: Variant;

procedure Init;
begin
  asm
    const C172 = [
      { id: 'none', name: 'Ohne (Aluminium)', main: null, trim: null },
      { id: 'navy', name: 'Navy & Rot', main: [0.010, 0.024, 0.075], trim: [0.34, 0.018, 0.012] },
      { id: 'royal', name: 'Königsblau', main: [0.025, 0.12, 0.48], trim: [0.20, 0.45, 0.80] },
      { id: 'green', name: 'Waldgrün', main: [0.035, 0.22, 0.12], trim: [0.86, 0.68, 0.12] },
      { id: 'burgundy', name: 'Bordeaux', main: [0.30, 0.025, 0.075], trim: [0.88, 0.72, 0.48] },
    ];
    const DR400 = [
      { id: 'classic', name: 'Klassisch', main: [0.012, 0.045, 0.20], trim: [0.42, 0.02, 0.015], tips: [0.42, 0.02, 0.015], body: [0.80, 0.80, 0.78] },
      { id: 'sunburst', name: 'Sunburst', main: [0.70, 0.13, 0.01], trim: [0.85, 0.55, 0.03], tips: [0.70, 0.13, 0.01], body: [0.80, 0.75, 0.60] },
      { id: 'aeroclub', name: 'Aéroclub', main: [0.018, 0.018, 0.022], trim: [0.55, 0.025, 0.02], tips: [0.55, 0.025, 0.02], body: [0.80, 0.80, 0.78] },
      { id: 'green', name: 'Racing Green', main: [0.008, 0.09, 0.035], trim: [0.62, 0.44, 0.10], tips: [0.008, 0.09, 0.035], body: [0.78, 0.76, 0.68] },
    ];
    const ORIVANTE = [[0.004, 0.10, 0.11, 1.0], [0.80, 0.24, 0.10, 0.0], [0.70, 0.71, 0.72, 0.0]];
    const KESTRALIS = [[0.006, 0.02, 0.10, 2.0], [0.85, 0.36, 0.02, 0.0], [0.006, 0.02, 0.10, 0.0]];
    const B747 = [
      { id: 'classic', name: 'Klassisch', main: [0.012, 0.03, 0.095], trim: [0.42, 0.025, 0.02], title: '', colours: [[0.012, 0.03, 0.095, 0.0], [0.42, 0.025, 0.02, 0.0], [0.46, 0.48, 0.51, 0.0], [0.34, 0.36, 0.39, 0.0]] },
      { id: 'orivante', name: 'Orivante', main: [0.004, 0.10, 0.11], trim: [0.80, 0.24, 0.10], title: 'ORIVANTE', colours: [...ORIVANTE, [0.40, 0.42, 0.45, 0.0]] },
      { id: 'kestralis', name: 'Kestralis', main: [0.006, 0.02, 0.10], trim: [0.85, 0.36, 0.02], title: 'KESTRALIS', colours: [...KESTRALIS, [0.38, 0.40, 0.43, 0.0]] },
    ];
    const FA18 = [
      { id: 'tactical', name: 'Taktisch grau', main: [0.20, 0.22, 0.24], trim: [0.12, 0.13, 0.15], colours: [[0, 0, 0, 0], [0, 0, 0, 0]] },
      { id: 'arctic', name: 'Arktis', main: [0.62, 0.64, 0.66], trim: [0.30, 0.33, 0.36], colours: [[0.62, 0.64, 0.66, 1.0], [0.30, 0.33, 0.36, 0.0]] },
      { id: 'desert', name: 'Wüste', main: [0.42, 0.30, 0.17], trim: [0.20, 0.16, 0.10], colours: [[0.42, 0.30, 0.17, 1.0], [0.20, 0.16, 0.10, 0.0]] },
    ];
    @FLiveries = {
      c172: { list: C172, def: 'navy' },
      dr400: { list: DR400, def: 'classic' },
      b747: { list: B747, def: 'classic' },
      fa18: { list: FA18, def: 'tactical' },
    };
  end;
end;

function LIVERIES: Variant;
begin
  if IsUndef(FLiveries) then Init;
  result := FLiveries;
end;

function C172_LIVERIES: Variant;
begin
  result := LIVERIES.c172.list;
end;

function DR400_LIVERIES: Variant;
begin
  result := LIVERIES.dr400.list;
end;

function B747_LIVERIES: Variant;
begin
  result := LIVERIES.b747.list;
end;

function FA18_LIVERIES: Variant;
begin
  result := LIVERIES.fa18.list;
end;

function DEFAULT_LIVERY: String;
begin
  result := LIVERIES.c172.def;
end;

function liveriesOf(aircraft: String): Variant;
begin
  result := OrElse(LIVERIES[aircraft], LIVERIES.c172);
end;

function findScheme(id, aircraft: String): Variant;
begin
  var o := liveriesOf(aircraft);
  var list := o.list;
  for var pass := 0 to 1 do
  begin
    var want := id;
    if pass = 1 then want := o.def;
    for var i := 0 to ArrLen(list) - 1 do
      if JStr(list[i].id) = want then exit(list[i]);
  end;
  result := Undefined;
end;

function liveryUniform(id: String; aircraft: String = 'c172'): Variant;
begin
  var l := findScheme(id, aircraft);
  var f: array of Float;
  if Truthy(l.colours) then
  begin
    for var i := 0 to ArrLen(l.colours) - 1 do
      for var j := 0 to ArrLen(l.colours[i]) - 1 do
        f.Add(l.colours[i][j]);
    exit(F32(Variant(f)));
  end;
  if not Truthy(l.main) then exit(F32(8));
  for var j := 0 to 2 do f.Add(l.main[j]);
  f.Add(1);
  for var j := 0 to 2 do f.Add(l.trim[j]);
  f.Add(0);
  if Truthy(l.body) then
  begin
    for var j := 0 to 2 do f.Add(l.tips[j]);
    f.Add(0);
    for var j := 0 to 2 do f.Add(l.body[j]);
    f.Add(0);
  end;
  result := F32(Variant(f));
end;

function liveryTitle(id: String; aircraft: String = 'c172'): String;
begin
  result := JStr(OrElse(findScheme(id, aircraft).title, ''));
end;

function cssColour(c: Variant): String;

  function s(v: Float): Integer;
  begin
    if v <= 0.0031308 then result := Round(MathRound(255 * (12.92 * v)))
    else result := Round(MathRound(255 * (1.055 * Pow(v, 1 / 2.4) - 0.055)));
  end;

begin
  result := 'rgb(' + IntToStr(s(c[0])) + ', ' + IntToStr(s(c[1])) + ', ' + IntToStr(s(c[2])) + ')';
end;

end.
