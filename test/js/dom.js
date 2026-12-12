"use strict";

const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

class El {
  constructor(selector) {
    this.selector = selector;
    this.value = "";
    this.hidden = false;
    this.disabled = false;
    this.checked = true;
    this.textContent = "";
    this.innerHTML = "";
    this.dataset = {};
    this.style = {};
    this.listeners = {};
    this.classes = new Set();
    this.classList = {
      add: (c) => this.classes.add(c),
      remove: (c) => this.classes.delete(c),
      contains: (c) => this.classes.has(c),
      toggle: (c, on) => {
        const want = on === undefined ? !this.classes.has(c) : on;
        if (want) this.classes.add(c);
        else this.classes.delete(c);
        return want;
      }
    };
  }

  addEventListener(type, fn) {
    (this.listeners[type] = this.listeners[type] || []).push(fn);
  }

  fire(type, extra = {}) {
    const event = { type, target: this, defaultPrevented: false, shiftKey: false, ...extra };
    event.preventDefault = () => {
      event.defaultPrevented = true;
    };
    (this.listeners[type] || []).forEach((fn) => fn(event));
    return event;
  }

  closest() {
    return null;
  }

  querySelector() {
    return null;
  }

  querySelectorAll() {
    return [];
  }

  scrollIntoView() {}

  getBoundingClientRect() {
    return { left: 0, right: 0, top: 0, bottom: 0 };
  }
}

function loadApp(route) {
  const els = new Map();
  const get = (selector) => {
    if (!els.has(selector)) els.set(selector, new El(selector));
    return els.get(selector);
  };
  const calls = [];
  const timers = { cleared: [], next: 1 };
  const alerts = [];
  const opens = [];
  const clips = [];
  const location = { hash: "" };
  const document = new El("document");
  document.body = new El("body");
  document.querySelector = (selector) => (selector.startsWith("meta[") ? { content: "tok-123" } : get(selector));
  const fetch = async (url, options = {}) => {
    const call = { method: options.method || "GET", url, headers: options.headers || {}, body: options.body ? JSON.parse(options.body) : null };
    calls.push(call);
    const res = route(call);
    return { ok: res.status >= 200 && res.status < 300, status: res.status, text: async () => JSON.stringify(res.body) };
  };
  const sandbox = {
    document,
    window: Object.assign(new El("window"), { open: (url, target, features) => (opens.push({ url, target, features, callsBefore: calls.length }), {}) }),
    navigator: { clipboard: { writeText: async (text) => void clips.push(text) } },
    location,
    fetch,
    alert: (m) => alerts.push(m),
    CSS: { escape: (s) => s },
    requestAnimationFrame: (f) => f(),
    setInterval: () => timers.next++,
    clearInterval: (id) => timers.cleared.push(id),
    setTimeout,
    console
  };
  const ctx = vm.createContext(sandbox);
  const source = fs.readFileSync(path.join(__dirname, "..", "..", "public", "app.js"), "utf8");
  vm.runInContext(source, ctx);
  const evaluate = (code) => vm.runInContext(code, ctx);
  const settle = async () => {
    for (let i = 0; i < 40; i++) await new Promise((r) => setImmediate(r));
  };
  return { ctx, el: get, calls, timers, alerts, opens, clips, location, evaluate, settle };
}

module.exports = { loadApp };
