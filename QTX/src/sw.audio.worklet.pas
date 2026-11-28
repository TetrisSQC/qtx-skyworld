unit sw.audio.worklet;

// 1:1 port of NativeJS/src/audio/worklet.js
// The sound's AudioWorklet: runs the synth (sw.audio.synth) on the audio thread.
// The main thread (sw.audio.audio) posts {params} once a frame and {events}
// for one-off sounds.
//
// The worklet is index.js itself, started with the role 'synth' (as the workers
// are): WorkletModuleUrl makes a module of index.js's text with that role and
// the call of main() appended; SynthWorkletMain registers the processor.

interface

uses
  qtx.sysutils, sw.js, sw.workers, sw.audio.synth;

// in the worklet scope: register 'qtxflight-synth'
procedure SynthWorkletMain;
// on the main thread: a promise of the module URL for audioWorklet.addModule
function WorkletModuleUrl: Variant;

implementation

function makeSynth(rate: Float): TSynth;
begin
  result := TSynth.Create(rate);
end;

procedure onPort(sy: TSynth; d: Variant);
begin
  if Truthy(d.params) then sy.setParams(d.params);
  if Truthy(d.events) then
    for var i := 0 to ArrLen(d.events) - 1 do sy.event(d.events[i]);
end;

procedure render(sy: TSynth; L, R: Variant; n: Integer);
begin
  sy.process(L, R, n, 0);
end;

procedure SynthWorkletMain;
begin
  asm
    class QtxFlightSynth extends AudioWorkletProcessor {
      constructor() {
        super();
        // `sampleRate` is a global of the AudioWorkletGlobalScope.
        this.synth = @makeSynth(sampleRate);
        this.port.onmessage = (m) => @onPort(this.synth, m.data);
      }
      process(inputs, outputs) {
        const out = outputs[0];
        const L = out[0];
        if (!L) return true;
        // (a mono output gets the left channel only)
        @render(this.synth, L, out[1] || new Float32Array(L.length), L.length);
        return true;
      }
    }
    registerProcessor('qtxflight-synth', QtxFlightSynth);
  end;
end;

var gModuleUrl: Variant;

function WorkletModuleUrl: Variant;
begin
  if not Truthy(gModuleUrl) then
  begin
    var url := ScriptUrl;
    // (written `main()` without the semicolon: the IDE strips the text `main();` from index.js, string literals included)
    var tail := #10 + 'globalThis.__swRole = "synth";' + #10 + 'main()' + #10;
    asm
      @gModuleUrl = fetch(@url).then((r) => r.text()).then((text) => URL.createObjectURL(new Blob([text, @tail], { type: 'text/javascript' })));
    end;
  end;
  result := gModuleUrl;
end;

end.
