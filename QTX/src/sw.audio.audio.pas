unit sw.audio.audio;

// 1:1 port of NativeJS/src/audio/audio.js
// The sound, main-thread side: opens the AudioContext, loads the synth's
// AudioWorklet (sw.audio.worklet, which runs sw.audio.synth) and tells it once a frame
// what the aircraft and camera are doing (sw.audio.params). Browsers only allow
// sound after a user gesture: call `start` from a click.
//
//   var audio := TAudio.Create;
//   audio.start;                               // e.g. in the "Starten" click handler (a promise)
//   audio.update(dt, frame);                   // frame: a TAudioFrame
//   audio.setVolume(0.8); audio.mute(true);
//   audio.thunder(2500, O([...])); audio.setRain(0.6); audio.thud(1); audio.click('switch');
// (JS `Audio`; `update(dt, o)` takes a TAudioFrame instead of a JS object)

interface

uses
  qtx.sysutils, sw.js, sw.audio.synth, sw.audio.params, sw.audio.worklet;

type
  TAudio = class
  public
    ctx, node: Variant;
    volume: Float;
    muted: Boolean;
    rain, hail: Float;
    listener: TListener;
    queue: Variant;
    // a promise, or null
    starting: Variant;
    constructor Create;
    // Open the sound (call from a user gesture). Safe to call again; resolves once running.
    function start: Variant;
    function running: Boolean;
    // Once a frame. dt: real seconds.
    procedure update(dt: Float; o: TAudioFrame);
    procedure flush(params: Variant);
    // Overall volume, 0..1.
    procedure setVolume(v: Float);
    // Silence everything (and resume when unmuted).
    procedure mute(&on: Boolean);
    // A one-off sound: {type: boom|snap|bump|touch|clunk|crunch|splash|click|thunder, s, ...}.
    procedure event(e: Variant);
    // Lightning struck `distanceM` from the camera: the thunder arrives at the
    // speed of sound. opts: {far, power ~0.5..2, pan -1 left .. 1 right, delay (s; default distance / 343)}.
    procedure thunder(distanceM: Float; opts: Variant);
    // Rain where the camera is, 0..1, and how much of it is hail, 0..1.
    procedure setRain(intensity: Float; ahail: Float = 0);
    // Something hit the airframe (a bird strike): a thud, strength ~0.3..2.
    procedure thud(strength: Float = 1);
    // A cockpit control clicked: kind 'switch' | 'knob' | 'lever'.
    procedure click(kind: String = 'switch'; strength: Float = 1);
    // Close the sound for good.
    procedure close;
  end;

implementation

function clamp01(v: Variant): Float;
begin
  var x := JNum(v);
  if IsNaNJS(x) then x := 0;
  result := Max(0, Min(1, x));
end;

constructor TAudio.Create;
begin
  ctx := JNull;
  node := JNull;
  volume := 0.8;
  muted := false;
  rain := 0;
  hail := 0;
  listener := TListener.Create;
  queue := NewArr;
  starting := JNull;
end;

function TAudio.start: Variant;
begin
  var me := Self;
  if Truthy(starting) then
    exit(starting.then(function (x: Variant): Variant
      begin
        result := false;
        if Truthy(me.ctx) and (JStr(me.ctx.state) = 'suspended') then result := me.ctx.resume();
      end));
  var ok := procedure (r: Variant)
    begin
      var nd := r[0];
      me.ctx := r[1];
      me.node := nd;
      if ArrLen(me.queue) > 0 then me.flush(NewObj);
    end;
  var fail := procedure (e: Variant)
    begin
      ConsoleWarn('audio: ' + JStr(e.message));
      me.starting := JNull;
      JSRethrow(e);
    end;
  var okv, failv: Variant;
  asm @okv = @ok; @failv = @fail; end;
  var modUrl := WorkletModuleUrl;
  asm
    @starting = (async () => {
      const AC = globalThis.AudioContext || globalThis.webkitAudioContext;
      if (!AC) throw new Error('no Web Audio');
      const ctx = new AC({ latencyHint: 'interactive' });
      // (resume within the gesture, before the module load awaits)
      const resumed = ctx.resume();
      await ctx.audioWorklet.addModule(await @modUrl);
      const node = new AudioWorkletNode(ctx, 'qtxflight-synth', { numberOfInputs: 0, numberOfOutputs: 1, outputChannelCount: [2] });
      node.connect(ctx.destination);
      await resumed;
      return [node, ctx];
    })().then(@okv, @failv);
  end;
  result := starting;
end;

function TAudio.running: Boolean;
begin
  result := Truthy(node) and Truthy(ctx) and (JStr(ctx.state) = 'running');
end;

procedure TAudio.update(dt: Float; o: TAudioFrame);
begin
  o.rain := rain;
  o.hail := hail;
  if muted then o.master := 0 else o.master := volume;
  var r := listener.update(dt, o);
  var evs := r.events;
  for var i := 0 to ArrLen(evs) - 1 do queue.push(evs[i]);
  if Truthy(node) then flush(r.params)
  else if ArrLen(queue) > 64 then queue.splice(0, ArrLen(queue) - 64);
end;

procedure TAudio.flush(params: Variant);
begin
  var events := queue;
  queue := NewArr;
  if ArrLen(events) > 0 then node.port.postMessage(O(['params', params, 'events', events]))
  else node.port.postMessage(O(['params', params]));
end;

procedure TAudio.setVolume(v: Float);
begin
  volume := clamp01(v);
  var m: Float := volume;
  if muted then m := 0;
  if Truthy(node) then node.port.postMessage(O(['params', O(['master', m])]));
end;

procedure TAudio.mute(&on: Boolean);
begin
  muted := &on;
  var m: Float := volume;
  if muted then m := 0;
  if Truthy(node) then node.port.postMessage(O(['params', O(['master', m])]));
end;

procedure TAudio.event(e: Variant);
begin
  if ArrLen(queue) < 64 then queue.push(e);
end;

procedure TAudio.thunder(distanceM: Float; opts: Variant);
begin
  if IsNullish(opts) then opts := NewObj;
  var d := distanceM;
  if IsNaNJS(d) then d := 0;
  var near := Max(d, 30);
  event(O(['type', 'thunder', 'near', near, 'far', Coalesce(opts.far, near + 4000), 'power', Coalesce(opts.power, 1),
    'pan', Coalesce(opts.pan, 0), 'delay', Coalesce(opts.delay, near / 343)]));
end;

procedure TAudio.setRain(intensity: Float; ahail: Float = 0);
begin
  rain := clamp01(intensity);
  hail := clamp01(ahail);
end;

procedure TAudio.thud(strength: Float = 1);
begin
  event(O(['type', 'bump', 's', strength]));
end;

procedure TAudio.click(kind: String = 'switch'; strength: Float = 1);
begin
  event(O(['type', 'click', 'kind', kind, 's', strength]));
end;

procedure TAudio.close;
begin
  if Truthy(node) then node.disconnect();
  if Truthy(ctx) then ctx.close();
  node := JNull;
  ctx := JNull;
  starting := JNull;
end;

end.
