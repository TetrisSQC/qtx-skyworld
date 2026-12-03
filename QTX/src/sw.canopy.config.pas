unit sw.canopy.config;

// 1:1 port of NativeJS/src/canopy/config.js
// The canopy weather system's settings (CanopyWeatherConfig): on or off, the
// quality, where the rain comes from (the weather, or set by hand) and how
// strong. Kept in this browser (localStorage, through main keep).
// Settings stay JS objects: {on, quality, mode, amount}.

interface

uses
  qtx.sysutils, sw.js;

type
  // read(key) -> the stored string or null; write(key, value)
  TCanopyRead = function(const key: String): Variant;
  TCanopyWrite = procedure(const key, value: String);

// Per quality: drops in the pool, texels across a pane in the water map, how
// many of the drops the rain puts down (1 = all), whether drops merge and
// leave trails, and the refraction pass (0 none: the glass shader only
// shades the drops; 1 sharp; 2 with a little blur and colour fringes).
function CANOPY_QUALITY: Variant;
// the defaults: a phone starts on low
function canopyDefaults(phone: Boolean): Variant;
// The settings from `read(key)` (null = not set).
function loadCanopyConfig(read: TCanopyRead; phone: Boolean): Variant;
// Keeps the settings with `write(key, value)`.
procedure saveCanopyConfig(write: TCanopyWrite; c: Variant);
// The rain on the glass (0..1) from the weather's: automatic follows it,
// the amount scaling it (0.5 = as it is, 1 = twice); manual is the amount.
function canopyRain(c: Variant; weatherRain: Float): Float;

implementation

const
  K_ON = 'sw-canopy';
  K_QUALITY = 'sw-canopy-q';
  K_MODE = 'sw-canopy-mode';
  K_AMOUNT = 'sw-canopy-amt';

var FQuality: Variant;

function CANOPY_QUALITY: Variant;
begin
  if not Truthy(FQuality) then
    asm
      @FQuality = {
        low: { drops: 4096, map: 512, density: 0.35, merge: false, trails: false, refract: 0 },
        medium: { drops: 12288, map: 1024, density: 0.7, merge: true, trails: true, refract: 1 },
        high: { drops: 32768, map: 1536, density: 1, merge: true, trails: true, refract: 2 },
      };
    end;
  result := FQuality;
end;

function canopyDefaults(phone: Boolean): Variant;
begin
  var q := 'high';
  if phone then q := 'low';
  result := O(['on', true, 'quality', q, 'mode', 'auto', 'amount', 0.5]);
end;

function loadCanopyConfig(read: TCanopyRead; phone: Boolean): Variant;
begin
  var c := canopyDefaults(phone);
  var on := read(K_ON);
  if not IsNullish(on) then c.on := not SameValue(on, '0');
  var q := read(K_QUALITY);
  if Truthy(q) and Truthy(CANOPY_QUALITY[JStr(q)]) then c.quality := q;
  var m := read(K_MODE);
  if SameValue(m, 'auto') or SameValue(m, 'manual') then c.mode := m;
  var a := JNum(read(K_AMOUNT));
  if (not IsNullish(read(K_AMOUNT))) and (a >= 0) and (a <= 1) then c.amount := a;
  result := c;
end;

procedure saveCanopyConfig(write: TCanopyWrite; c: Variant);
begin
  if Truthy(c.on) then write(K_ON, '1') else write(K_ON, '0');
  write(K_QUALITY, JStr(c.quality));
  write(K_MODE, JStr(c.mode));
  write(K_AMOUNT, JStr(c.amount));
end;

function canopyRain(c: Variant; weatherRain: Float): Float;
begin
  if SameValue(c.mode, 'manual') then result := JNum(c.amount)
  else result := Min(Max(weatherRain, 0) * JNum(c.amount) * 2, 1);
end;

end.
