unit sw.pwa;

// 1:1 port of NativeJS/src/pwa.js
// Installable app: registers the service worker (production builds only;
// in the dev server it would serve stale modules), offers to install from
// the start screen, and says when a new version has arrived.
//
// Chrome, Edge and Android hand us their install prompt; Safari on the
// iPhone and iPad has none: there the button explains the way through the
// share menu ("Zum Home-Bildschirm").
//
// PORT: the original runs at module load; here sw.main calls setupPwa. Vite's
// `import.meta.env.DEV` is "served by tools/serve.mjs" (the page under /app/).

interface

uses
  qtx.sysutils, sw.js;

procedure setupPwa(installButton: Variant);

implementation

function isIos: Boolean;
begin
  asm @result = /iPhone|iPad|iPod/.test(navigator.userAgent) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1); end;
end;

function installed: Boolean;
begin
  asm @result = matchMedia('(display-mode: standalone), (display-mode: fullscreen)').matches || navigator.standalone === true; end;
end;

function isDev: Boolean;
begin
  asm @result = typeof location !== 'undefined' && location.pathname.startsWith('/app/'); end;
end;

// a small note at the bottom of the screen, with an optional button; returns its element
function toast(const html, button: String; onClick: Variant; ms: Integer = 0): Variant;
begin
  asm
    {
      document.getElementById('pwa-toast')?.remove();
      const t = document.createElement('div');
      t.id = 'pwa-toast';
      t.setAttribute('role', 'status');
      t.innerHTML = '<span>' + (@html) + '</span>' + ((@button) ? '<button type="button" class="go">' + (@button) + '</button>' : '') + '<button type="button" class="x" aria-label="Schließen">✕</button>';
      t.querySelector('.x').onclick = () => t.remove();
      if (@button) t.querySelector('.go').onclick = () => (@onClick)?.();
      document.body.append(t);
      if (@ms) setTimeout(() => t.remove(), @ms);
      @result = t;
    }
  end;
end;

procedure setupPwa(installButton: Variant);
begin
  var hasSw: Boolean;
  asm @hasSw = typeof navigator !== 'undefined' && 'serviceWorker' in navigator; end;
  if not hasSw or isDev then exit;
  var reload: Variant;
  asm @reload = () => location.reload(); end;
  var onLoad := procedure (e: Variant)
    begin
      var hadController: Boolean;
      asm @hadController = !!navigator.serviceWorker.controller; end;
      var regP: Variant;
      asm @regP = navigator.serviceWorker.register(new URL('sw.js', document.baseURI)); end;
      regP.then(procedure (reg: Variant)
        begin
          // a new version took over (sw.js activates at once): offer to load it
          var shown := false;
          var onChange := procedure (ev: Variant)
            begin
              if not hadController or shown then exit;
              shown := true;
              toast('SkyWorld wurde aktualisiert.', 'Neu laden', reload);
            end;
          var ocv: Variant;
          asm @ocv = @onChange; end;
          // (an app left open for days looks for one now and then)
          asm
            navigator.serviceWorker.addEventListener('controllerchange', @ocv);
            setInterval(() => (@reg).update().catch(() => {}), 60 * 60 * 1000);
          end;
        end).catch(procedure (err: Variant)
        begin
          asm console.warn('service worker:', @err); end;
        end);
    end;
  var olv: Variant;
  asm @olv = @onLoad; window.addEventListener('load', @olv); end;

  if not Truthy(installButton) or installed then exit;
  var deferred: Variant := JNull;
  var onPrompt := procedure (e: Variant)
    begin
      e.preventDefault();
      deferred := e;
      installButton.hidden := false;
    end;
  var onInstalled := procedure (e: Variant)
    begin
      deferred := JNull;
      installButton.hidden := true;
      toast('SkyWorld ist installiert.', '', JNull, 4000);
    end;
  var opv, oiv: Variant;
  asm @opv = @onPrompt; @oiv = @onInstalled; window.addEventListener('beforeinstallprompt', @opv); window.addEventListener('appinstalled', @oiv); end;
  // Safari on iOS: no prompt, the button explains the share menu
  if isIos then installButton.hidden := false;
  var onClick := procedure (e: Variant)
    begin
      if Truthy(deferred) then
      begin
        deferred.prompt();
        deferred.userChoice.then(procedure (x: Variant)
          begin
            deferred := JNull;
            installButton.hidden := true;
          end);
      end
      else if isIos then
        toast('Tippe unten in Safari auf <b>Teilen</b> <svg class="pwa-share" viewBox="0 0 24 24" width="16" height="16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3v12M8 7l4-4 4 4"/><path d="M6 11H5a1 1 0 0 0-1 1v8a1 1 0 0 0 1 1h14a1 1 0 0 0 1-1v-8a1 1 0 0 0-1-1h-1"/></svg> und dann auf <b>„Zum Home-Bildschirm“</b>. SkyWorld startet dann im Vollbild wie eine App und funktioniert auch offline.', '', JNull);
    end;
  var ocl: Variant;
  asm @ocl = @onClick; (@installButton).addEventListener('click', @ocl); end;
end;

end.
