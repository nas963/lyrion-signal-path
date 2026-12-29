const test = require('node:test');
const assert = require('node:assert');
const sp = require('../src/SignalPath/HTML/EN/plugins/SignalPath/material/signalpath.js');

// a document that only knows elements, classes and text
class El {
    constructor(tag) { this.tag = tag; this.children = []; this.className = ''; this.text = ''; this.attrs = {}; }
    appendChild(c) { this.children.push(c); return c; }
    setAttribute(k, v) { this.attrs[k] = v; }
    addEventListener() {}
    set textContent(v) { this.text = '' + v; this.children = []; }
    get textContent() { return this.text + this.children.map(c => c.textContent).join(''); }
    set innerHTML(v) { throw new Error('innerHTML is not allowed'); }
    all() { return [this].concat(...this.children.map(c => c.all())); }
}
const doc = { createElement: t => new El(t) };
const step = (o) => Object.assign({ key: 'player', title: 'Room', text: 'SqueezeLite', quality: 'lossless', warnings: [], notes: [] }, o);
const path = (steps) => ({ quality: 'processed', label: 'Processed', title: 'Signal path', close: 'Close', steps });
const state = (o) => Object.assign({ player: 'aa', url: 'file:///a.flac', playing: true, volume: 50 }, o);

test('the key changes with player, track, play state and volume only', () => {
    const k = sp.requestKey(state());
    for (const o of [{ player: 'bb' }, { url: 'x' }, { playing: false }, { volume: 51 }]) {
        assert.notStrictEqual(sp.requestKey(state(o)), k, JSON.stringify(o));
    }
    assert.strictEqual(sp.requestKey(state({ position: 12 })), k);
    assert.strictEqual(sp.requestKey({ player: undefined, url: 'x' }), null, 'no player: nothing to ask');
});

test('an answer to an older question is dropped', () => {
    assert.strictEqual(sp.accept('a', 'a'), true);
    assert.strictEqual(sp.accept('a', 'b'), false);
    assert.strictEqual(sp.accept('a', null), false);
});

test('names are text, never HTML', () => {
    const name = '<img onerror=x> & "B"';
    const root = sp.dialogNodes(path([step({ title: name, warnings: ['<b>w</b>'] })]), doc);
    assert.ok(root.textContent.includes(name));
    assert.ok(root.textContent.includes('<b>w</b>'));
    assert.ok(!root.all().some(e => 'img' === e.tag || 'b' === e.tag));
});

test('every step with its quality, warnings and notes', () => {
    const root = sp.dialogNodes(path([step({ title: 'File' }), step({ quality: 'processed', warnings: ['w1'], notes: ['n1', 'n2'] })]), doc);
    const cls = c => root.all().filter(e => e.className.split(' ').includes(c));
    assert.strictEqual(cls('sp-step').length, 2);
    assert.strictEqual(cls('sp-warning').length, 1);
    assert.strictEqual(cls('sp-note').length, 2);
    assert.strictEqual(cls('sp-q-processed').length, 2, 'the verdict and the step');
});

test('the mark: none without steps, "!" with a warning', () => {
    assert.strictEqual(sp.markFor(null), null);
    assert.strictEqual(sp.markFor(path([])), null);
    assert.deepStrictEqual(sp.markFor(path([step()])), { cls: 'sp-mark sp-q-processed', text: '\u25cf', title: 'Signal path: Processed' });
    assert.strictEqual(sp.markFor(path([step({ warnings: ['w'] })])).text, '\u25cf!');
    assert.strictEqual(sp.markFor(path([step({ notes: ['n'] })])).text, '\u25cf');
});

test('asked again until the DAC can be compared, then only while the dialog is open', () => {
    const p = o => Object.assign(path([step()]), o);
    assert.strictEqual(sp.nextIn(p({ settled: 0 }), false, 1), 3000);
    assert.strictEqual(sp.nextIn(p({ settled: 0 }), false, 40), 0, 'not for ever');
    assert.strictEqual(sp.nextIn(p({ settled: 1 }), false, 1), 0);
    assert.strictEqual(sp.nextIn(p({ settled: 1 }), true, 40), 5000);
    assert.strictEqual(sp.nextIn(null, false, 1), 0);
});

test('keys do not reach Material while the dialog is open, nor the release of the Esc that closed it', () => {
    const keys = sp.keyFilter();
    const down = k => keys('keydown', k, true), up = (k, open) => keys('keyup', k, open);
    assert.deepStrictEqual(keys('keydown', 'Escape', false), { stop: false, close: false });
    assert.deepStrictEqual(down('Backspace'), { stop: true, close: false });
    assert.deepStrictEqual(down('Escape'), { stop: true, close: true });
    assert.deepStrictEqual(up('Escape', false), { stop: true, close: false });
    assert.deepStrictEqual(up('Escape', false), { stop: false, close: false }, 'only once');
});

test('an open dialog waits while the next track starts, and closes when nothing plays', () => {
    assert.strictEqual(sp.isOver(null), false);
    assert.strictEqual(sp.isOver(Object.assign(path([]), { settled: 0 })), false);
    assert.strictEqual(sp.isOver(Object.assign(path([]), { settled: 1 })), true);
    assert.strictEqual(sp.isOver(Object.assign(path([step()]), { settled: 1 })), false);
});

test('while the dialog is open, Material\'s "esc" (also its back button) closes only the dialog', () => {
    const got = [], bus = Object.create({ $emit(n, v) { got.push([n, v]); return this; } });
    let closed = 0;
    const release = sp.guardEsc(bus, () => { closed++; });
    bus.$emit('esc');
    assert.strictEqual(closed, 1);
    assert.strictEqual(bus.$emit('playerStatus', 5), bus);
    assert.deepStrictEqual(got, [['playerStatus', 5]]);
    release();
    bus.$emit('esc');
    assert.strictEqual(closed, 1);
    assert.deepStrictEqual(got[1], ['esc', undefined]);
    assert.ok(!Object.prototype.hasOwnProperty.call(bus, '$emit'), 'nothing is left behind');
});

test('a line of its own for the mark only where Material draws no format line', () => {
    const box = (...kids) => {
        const b = new El('div');
        b.children = kids;
        b.querySelector = sel => b.children.find(c => c.className.split(' ').includes(sel.slice(1))) || null;
        b.insertBefore = (el, before) => { b.children.splice(before ? b.children.indexOf(before) : b.children.length, 0, el); el.remove = () => { b.children = b.children.filter(c => c !== el); }; };
        Object.defineProperty(b, 'firstChild', { get: () => b.children[0] || null });
        return b;
    };
    const tech = new El('div'), time = new El('div');
    tech.className = 'flex np-tech ellipsis';
    const b = box(time);
    const line = sp.ownLine(b, true, doc);
    assert.deepStrictEqual(b.children, [line, time], 'first, where the format line would be');
    assert.ok(!/np-tech/.test(line.className), 'other plugins write into .np-tech');
    assert.strictEqual(sp.ownLine(b, true, doc), line, 'made once');
    assert.strictEqual(sp.ownLine(b, false, doc), null);
    assert.deepStrictEqual(b.children, [time], 'gone without a path');
    sp.ownLine(b, true, doc);
    b.children.splice(1, 0, tech);
    assert.strictEqual(sp.ownLine(b, true, doc), null);
    assert.deepStrictEqual(b.children, [tech, time], 'gone when Material draws its line');
});
