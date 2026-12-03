program SkyWorld;

// SkyWorld Flight Simulator (Quartex Pascal port of NativeJS/).
// One index.js serves every role: the page (a document), the workers
// (sw.workers: started with self.__swRole set) and Node test runs (no
// document, no worker: the ported functions are exported on globalThis.__sw).

uses
  qtx.sysutils,
  sw.js,
  sw.math,
  sw.geo,
  sw.workers,
  sw.aircraft.spec,
  sw.aircraft.liveries,
  sw.detail.earcut,
  sw.airfield.models,
  sw.mvt,
  sw.airframe,
  sw.render.instruments,
  sw.aircraft.c172_spec,
  sw.aircraft.c172_model,
  sw.aircraft.dr400_model,
  sw.aircraft.dr400_spec,
  sw.aircraft.b747_model,
  sw.aircraft.b747_deck,
  sw.aircraft.b747_build,
  sw.aircraft.b747_spec,
  sw.aircraft.b747_ao,
  sw.aircraft.fa18_model,
  sw.aircraft.fa18_pit,
  sw.aircraft.fa18_spec,
  sw.airports,
  sw.nav,
  sw.damage,
  sw.plane,
  sw.gauges,
  sw.rain,
  sw.season,
  sw.icing,
  sw.gust,
  sw.orographic,
  sw.wake,
  sw.turbines,
  sw.replay,
  sw.flightsave,
  sw.aitraffic,
  sw.checklist,
  sw.ground,
  sw.skyglow,
  sw.render.bloom,
  sw.render.rainbow,
  sw.canopy.system,
  sw.aircraft.heli_model,
  sw.aircraft.heli_spec,
  sw.aircraft.a350_model,
  sw.aircraft.a350_deck,
  sw.aircraft.a350_spec,
  sw.checklist_ui,
  sw.ground_ui,
  sw.apbar_ui,
  sw.flights_ui,
  sw.selftest2,
  sw.storm,
  sw.weather,
  sw.autopilot,
  sw.pose,
  sw.terrain.geoid_data,
  sw.terrain.geoid,
  sw.airfield.geo,
  sw.airfield.field,
  sw.airfield.level,
  sw.airfield.traffic,
  sw.atc,
  sw.particles,
  sw.crash,
  sw.destruct,
  sw.birds,
  sw.mission,
  sw.career,
  sw.cockpit,
  sw.bindings,
  sw.input,
  sw.proxy,
  sw.radar,
  sw.radar_worker,
  sw.snowmap,
  sw.snow_worker,
  sw.live,
  sw.places,
  sw.water.snow,
  sw.water.spectrum,
  sw.terrain.tilebuild,
  sw.render.pit18,
  sw.render.shaders,
  sw.render.clouds_wgsl,
  sw.webgpu,
  sw.water.ocean_wgsl,
  sw.water.ocean,
  sw.render.renderer,
  sw.terrain.nightlights,
  sw.terrain.worker,
  sw.terrain.world,
  sw.render.particles,
  sw.render.rubble,
  sw.render.birds,
  sw.render.ao,
  sw.render.precip,
  sw.render.airfield,
  sw.render.clouds,
  sw.ui,
  sw.tutorial,
  sw.about,
  sw.worldmap,
  sw.minimap,
  sw.touch,
  sw.weather_ui,
  sw.controls_ui,
  sw.career_ui,
  sw.fg.xml,
  sw.fg.proxy,
  sw.fg.import,
  sw.fg.jsbsim,
  sw.fg.yasim,
  sw.fg.fit,
  sw.fg.model,
  sw.pwa,
  sw.fg.store,
  sw.hangar,
  sw.mission_ui,
  sw.detail.shaders,
  sw.detail.buildings,
  sw.detail.trees,
  sw.detail.roads,
  sw.detail.cars,
  sw.detail.build,
  sw.detail.worker,
  sw.detail.impostor,
  sw.detail.layer,
  sw.audio.synth,
  sw.audio.params,
  sw.audio.worklet,
  sw.audio.audio,
  sw.main,
  sw.selftest;

procedure WorkerMain(const role: String);
begin
  if role = 'b747ao' then B747AoWorkerMain
  else if role = 'radar' then RadarWorkerMain
  else if role = 'snow' then SnowWorkerMain
  else if role = 'terrain' then TerrainWorkerMain
  else if role = 'detail' then DetailWorkerMain
  else if role = 'synth' then SynthWorkletMain
  else if role = 'skyglow' then SkyglowWorkerMain
  else ConsoleError('unknown worker role ' + role);
end;

begin
  if HasDOM then
  begin
    // the page: the app (sw.main); QTX/test.html sets globalThis.__swSelfTest
    // to get the test exports in the browser instead
    var selfTest: Boolean;
    asm @selfTest = !!globalThis.__swSelfTest; end;
    if selfTest then
    begin
      ExportForTests;
      ExportForTests2;
    end
    else AppMain;
  end
  else if WorkerRole <> '' then
    WorkerMain(WorkerRole)
  else
  begin
    ExportForTests;
    ExportForTests2;
  end;
end.
