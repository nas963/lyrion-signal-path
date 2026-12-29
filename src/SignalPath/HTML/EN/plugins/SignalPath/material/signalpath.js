/**
 * Signal Path: a mark at the end of the format line on Material Skin's "Now Playing" page, and a dialog with every
 * step from the file to the DAC (as in Roon). Material loads this file (registerPluginJS, or the block in custom.js).
 *
 * The answer of ["signalpath","get"] holds finished texts; this script only draws them, always as text, never as HTML.
 * It asks when the track, the player, the play state or the volume changes, and every few seconds while the dialog is open.
 */
(function () {
    'use strict';

    var WAIT_MS = 200;
    var WAIT_LIMIT = 300;
    var TICK_MS = 500;
    var CALM_MS = 400;       // a change must last this long (the volume slider is dragged)
    var AGAIN_MS = 3000;     // asked again while the server says it is too early to compare the DAC ...
    var AGAIN_MAX = 40;      // ... at most this many times for one change
    var OPEN_MS = 5000;      // asked again this often while the dialog is open

    var QUALITIES = { lossless: 1, processed: 1, lossy: 1, unknown: 1 };

    // ---- plain functions (tested in node)

    // what an answer depends on; null without a player
    function requestKey(s) {
        return s && s.player ? JSON.stringify([s.player, s.url || "", !!s.playing, undefined === s.volume ? null : s.volume]) : null;
    }

    function accept(answerKey, currentKey) {
        return null !== currentKey && answerKey === currentKey;
    }

    function qualityClass(q) {
        return "sp-q-" + (QUALITIES[q] ? q : "unknown");
    }

    function markFor(path) {
        if (!path || !path.steps || !path.steps.length) {
            return null;
        }
        var warn = path.steps.some(function (s) { return s.warnings.length; });
        return { cls: "sp-mark " + qualityClass(path.quality), text: "\u25cf" + (warn ? "!" : ""), title: path.title + ": " + path.label };
    }

    // nothing plays, so there is nothing to show; not while a track is starting
    function isOver(p) {
        return !!p && !p.steps.length && !!p.settled;
    }

    // ms until the next question, 0: none
    function nextIn(p, isOpen, asked) {
        return p && !p.settled && asked < AGAIN_MAX ? AGAIN_MS : isOpen ? OPEN_MS : 0;
    }

    // which keys the dialog keeps from Material: all while it is open, and the release of the Esc that closed it
    // (Material goes back a page on it)
    function keyFilter() {
        var release = false;
        return function (type, k, isOpen) {
            if ("keyup" == type && release && "Escape" == k) {
                release = false;
                return { stop: true, close: false };
            }
            var esc = isOpen && "keydown" == type && "Escape" == k;
            release = release || esc;
            return { stop: isOpen, close: esc };
        };
    }

    // takes Material's "esc" message (Esc and the back button) while the dialog is open; returns what ends it.
    // Its popstate listener is older than ours, so the message is the only place to catch the back button.
    function guardEsc(bus, onEsc) {
        var emit = bus.$emit, own = Object.prototype.hasOwnProperty.call(bus, "$emit"), on = true;
        var mine = bus.$emit = function (name) {
            if (on && "esc" == name) {
                onEsc();
                return bus;
            }
            return emit.apply(bus, arguments);
        };
        return function () {
            on = false;
            if (bus.$emit !== mine) {
                return;    // somebody wrapped it after us
            }
            if (own) {
                bus.$emit = emit;
            } else {
                delete bus.$emit;
            }
        };
    }

    // Material draws no format line (.np-tech) for a single track when its technical info is off; the mark gets a line
    // of its own in that place. Not of the class np-tech, as Waveform would add its DR to it.
    function ownLine(box, wanted, doc) {
        var line = box.querySelector(".sp-line");
        if (!wanted || box.querySelector(".np-tech")) {
            if (line) {
                line.remove();
            }
            return null;
        }
        if (!line) {
            line = doc.createElement("div");
            line.className = "flex xs12 sp-line";
            box.insertBefore(line, box.firstChild);
        }
        return line;
    }

    // the card of the dialog, without the button
    function dialogNodes(path, doc) {
        function node(tag, cls, text) {
            var el = doc.createElement(tag);
            el.className = cls;
            if (undefined !== text) {
                el.textContent = text;
            }
            return el;
        }
        var root = node("div", "sp-body");
        var head = node("div", "sp-head");
        head.appendChild(node("div", "sp-title", path.title));
        head.appendChild(node("div", "sp-verdict " + qualityClass(path.quality), path.label));
        root.appendChild(head);
        path.steps.forEach(function (s) {
            var step = node("div", "sp-step");
            step.appendChild(node("div", "sp-dot " + qualityClass(s.quality)));
            var main = node("div", "sp-main");
            main.appendChild(node("div", "sp-name", s.title));
            if (s.text) {
                main.appendChild(node("div", "sp-text", s.text));
            }
            s.warnings.forEach(function (w) { main.appendChild(node("div", "sp-warning", w)); });
            s.notes.forEach(function (n) { main.appendChild(node("div", "sp-note", n)); });
            step.appendChild(main);
            root.appendChild(step);
        });
        return root;
    }

    if ("undefined" != typeof module && module.exports) {
        module.exports = { requestKey: requestKey, accept: accept, markFor: markFor, nextIn: nextIn, isOver: isOver, guardEsc: guardEsc, keyFilter: keyFilter, ownLine: ownLine, dialogNodes: dialogNodes };
        return;
    }

    // ---- in Material

    var np = null;
    var volume;               // from Material's player status
    var key = null;           // the question the shown path answers
    var due = 0;              // when to ask (0: not)
    var asks = 0;             // questions since the last change
    var busy = false;
    var path = null;
    var dialog = null;
    var shown = "";

    function globalType(name) {
        try {
            return (0, eval)("typeof " + name);
        } catch (e) {
            return "undefined";
        }
    }

    function missingGlobals() {
        return ["app", "lmsCommand"].filter(function (name) { return "undefined" == globalType(name); });
    }

    function findNp(vm) {
        if (vm.$options && "lms-now-playing" == vm.$options.name) {
            return vm;
        }
        var kids = vm.$children || [];
        for (var i = 0; i < kids.length; ++i) {
            var found = findNp(kids[i]);
            if (found) {
                return found;
            }
        }
        return undefined;
    }

    function state() {
        var st = np && np.$store && np.$store.state, ps = np && np.playerStatus;
        return { player: st && st.player && st.player.id, url: ps && ps.current && ps.current.url, playing: ps && ps.isplaying, volume: volume };
    }

    function ask() {
        var asked = key, player = state().player;
        busy = true;
        lmsCommand(player, ["signalpath", "get"]).then(function (resp) {
            var p = resp && resp.data && resp.data.result && resp.data.result.path;
            if (accept(asked, key)) {
                path = p && p.steps ? p : null;
                plan();
                draw();
            }
        }).catch(function () {
            if (accept(asked, key)) {
                plan();
            }
        }).then(function () {
            busy = false;
        });
    }

    function plan() {
        var ms = nextIn(path, !!dialog, asks);
        due = ms ? Date.now() + ms : 0;
    }

    function draw() {
        var mark = markFor(path);
        var boxes = document.querySelectorAll(".np-controls, .np-controls-wide");
        for (var b = 0; b < boxes.length; ++b) {
            ownLine(boxes[b], !!mark, document);
        }
        var lines = document.querySelectorAll(".np-tech, .sp-line");
        for (var i = 0; i < lines.length; ++i) {
            var line = lines[i], el = line.querySelector(".sp-mark");
            if (!mark) {
                if (el) {
                    el.remove();
                }
                continue;
            }
            if (!el) {
                el = document.createElement("span");
                el.addEventListener("click", function (ev) {
                    ev.preventDefault();
                    ev.stopPropagation();
                    open();
                });
            }
            if (line.lastElementChild !== el) {
                line.appendChild(el);    // after Waveform's DR
            }
            if (el.className != mark.cls) {
                el.className = mark.cls;
            }
            if (el.textContent != mark.text) {
                el.textContent = mark.text;
            }
            if (el.title != mark.title) {
                el.title = mark.title;
            }
        }
        fill();
    }

    var filter = keyFilter();

    function onKey(ev) {
        var f = filter(ev.type, ev.key, !!dialog);
        if (f.stop) {
            ev.stopPropagation();
            if ("Tab" == ev.key) {
                ev.preventDefault();    // the only control is the button
            }
        }
        if (f.close) {
            close();
        }
    }

    var release = null;

    // Material's back button used up its history entry: it gets a new one, so the next press goes back as before
    function onEsc() {
        close();
        if ("undefined" != globalType("addBrowserHistoryItem")) {
            addBrowserHistoryItem();
        }
    }

    function open() {
        if (dialog || !markFor(path)) {
            return;
        }
        var dark = np && np.$store && np.$store.state && np.$store.state.darkUi;
        var theme = dark || undefined === dark ? "theme--dark" : "theme--light";
        dialog = document.createElement("div");
        dialog.className = "sp-overlay";
        dialog.addEventListener("click", function (ev) {
            if (ev.target === dialog) {
                close();
            }
        });
        var card = document.createElement("div");
        card.className = "sp-card v-card v-sheet " + theme;
        card.setAttribute("role", "dialog");
        card.setAttribute("aria-modal", "true");
        card.setAttribute("aria-label", path.title);
        var content = document.createElement("div");
        content.className = "sp-content";
        card.appendChild(content);
        var button = document.createElement("button");
        button.type = "button";
        button.className = "sp-close v-btn v-btn--flat " + theme;
        button.textContent = path.close;
        button.addEventListener("click", close);
        card.appendChild(button);
        dialog.appendChild(card);
        (document.querySelector(".lms-app") || document.body).appendChild(dialog);
        if ("undefined" != globalType("bus")) {
            release = guardEsc(bus, onEsc);
        }
        shown = "";
        fill();
        button.focus();
        due = Date.now();
    }

    function close() {
        if (dialog) {
            dialog.remove();
            dialog = null;
            if (release) {
                release();
                release = null;
            }
        }
    }

    // the steps in the open dialog; built again only when something changed, so it stays where it was scrolled to
    function fill() {
        if (!dialog) {
            return;
        }
        if (isOver(path)) {
            close();
            return;
        }
        if (!markFor(path)) {
            return;    // the next track is starting: the dialog keeps the last answer until then
        }
        var now = JSON.stringify(path);
        if (now == shown) {
            return;
        }
        shown = now;
        var content = dialog.querySelector(".sp-content"), top = content.scrollTop;
        content.textContent = "";
        content.appendChild(dialogNodes(path, document));
        content.scrollTop = top;
    }

    function tick() {
        try {
            if (!np || np._isDestroyed) {
                np = findNp(app);
            }
            var now = Date.now(), s = state(), k = requestKey(s);
            if (k !== key) {
                var was = key ? JSON.parse(key) : [];
                if (was[0] !== s.player) {
                    close();
                }
                if (!k || was[0] !== s.player || was[1] !== (s.url || "")) {
                    path = null;    // another player or track: the old path is wrong at once
                }
                key = k;
                due = k ? now + CALM_MS : 0;
                asks = 0;
            }
            if (due && now >= due && !busy) {
                due = 0;    // the answer sets the next one
                asks++;
                ask();
            }
            draw();
        } catch (e) {
            console.warn("Signal Path:", e);
        }
    }

    function addStyle() {
        var css = document.createElement("style");
        css.textContent =
            ".sp-line { font-size: 85%; text-align: center; }" +
            "body.wf-np .sp-line { transform: translateY(calc(-1 * var(--wf-lift, 20px))); }" +    // as Waveform does with .np-tech
            ".sp-mark { cursor: pointer; padding: 0 6px; white-space: nowrap; font-weight: bold; font-size: 1.4em; line-height: 1; vertical-align: -.08em; display: inline-block; position: sticky; right: 0; }" +
            ".sp-mark.sp-q-lossless, .sp-verdict.sp-q-lossless { color: #b388ff; }" +
            ".sp-mark.sp-q-processed, .sp-verdict.sp-q-processed { color: #64b5f6; }" +
            ".sp-mark.sp-q-lossy, .sp-verdict.sp-q-lossy { color: #fbc02d; }" +
            ".sp-mark.sp-q-unknown, .sp-verdict.sp-q-unknown { color: #9e9e9e; }" +
            ".theme--light .sp-verdict.sp-q-lossless { color: #6a1fd0; }" +
            ".theme--light .sp-verdict.sp-q-processed { color: #1565c0; }" +
            ".theme--light .sp-verdict.sp-q-lossy { color: #8a6100; }" +
            ".theme--light .sp-verdict.sp-q-unknown { color: #616161; }" +
            ".sp-overlay { position: fixed; top: 0; right: 0; bottom: 0; left: 0; z-index: 9000; display: flex; align-items: center;" +
            " justify-content: center; background: rgba(0,0,0,.5); }" +
            ".sp-card { width: 480px; max-width: calc(100% - 24px); max-height: calc(100% - 48px); display: flex; flex-direction: column;" +
            " border-radius: 4px; text-align: left; }" +
            ".sp-content { overflow-y: auto; padding: 20px 20px 4px; font-size: 14px; line-height: 1.4; }" +
            ".sp-head { margin-bottom: 16px; }" +
            ".sp-title { font-size: 18px; }" +
            ".sp-verdict { font-weight: bold; }" +
            ".sp-step { display: flex; position: relative; padding-bottom: 14px; }" +
            ".sp-step:not(:last-child)::before { content: ''; position: absolute; left: 5px; top: 12px; bottom: -4px; width: 2px;" +
            " background: currentColor; opacity: .25; }" +
            ".sp-dot { flex: none; width: 12px; height: 12px; margin: 4px 14px 0 0; border-radius: 50%; position: relative; }" +
            ".sp-dot.sp-q-lossless { background: #9c64f5; }" +
            ".sp-dot.sp-q-processed { background: #3d94e0; }" +
            ".sp-dot.sp-q-lossy { background: #e0a800; }" +
            ".sp-dot.sp-q-unknown { background: #9e9e9e; }" +
            ".sp-main { min-width: 0; overflow-wrap: anywhere; }" +
            ".sp-name { font-weight: bold; }" +
            ".sp-text { opacity: .8; }" +
            ".sp-warning::before { content: '! '; font-weight: bold; }" +
            ".sp-warning { color: #ffb74d; }" +
            ".theme--light .sp-warning { color: #a84300; }" +
            ".sp-note { opacity: .7; font-style: italic; }" +
            ".sp-close { align-self: flex-end; margin: 4px 12px 10px; }";
        document.head.appendChild(css);
    }

    function install() {
        if (window.signalPathInstalled) {
            return;
        }
        window.signalPathInstalled = true;
        addStyle();
        if ("undefined" != globalType("bus")) {
            bus.$on("playerStatus", function (status) {
                volume = status && status.volume;
            });
        }
        window.addEventListener("keydown", onKey, true);
        window.addEventListener("keyup", onKey, true);
        setInterval(tick, TICK_MS);
        tick();
    }

    function waitForMaterial(attempt) {
        var missing = missingGlobals();
        if (0 == missing.length) {
            install();
        } else if (attempt < WAIT_LIMIT) {
            setTimeout(function () { waitForMaterial(attempt + 1); }, WAIT_MS);
        } else {
            console.warn("Signal Path: Material Skin changed, the mark is disabled. Missing: " + missing.join(", "));
        }
    }

    waitForMaterial(0);
})();
