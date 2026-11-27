"use strict";
// Linux stand-in for @ant/claude-native, whose real binding ships for Windows
// only. Every Windows/macOS-only feature (registry, Office, computer use,
// Windows Hello, ...) is left undefined: the app probes those with `?.` or
// `typeof` and turns the feature off.
//
// What the app cannot do without is safe-fs, the fd-relative file API that
// keeps agent file access inside a granted folder. Node has no openat(), so
// this resolves a root fd through /proc/self/fd and walks each path segment
// with lstat, refusing symlinks and non-directories on the way. That catches
// a symlink planted before the call; unlike the native openat2(RESOLVE_BENEATH)
// it cannot catch one swapped in between the check and the open.

const fs = require("node:fs");
const fsp = fs.promises;
const path = require("node:path");
const { constants: C } = fs;
const { promisify } = require("node:util");
// Raw descriptors, not FileHandles: the app closes them itself with fs.close.
const openFd = promisify(fs.open);

function err(code, message, extra) {
  return Object.assign(new Error(`${code}: ${message}`), { code, ...extra });
}

function rootPath(fd) {
  if (!Number.isInteger(fd) || fd < 0) throw err("EBADF", "bad root descriptor");
  return `/proc/self/fd/${fd}`;
}

function checkSegment(seg) {
  if (typeof seg !== "string" || seg === "" || seg === "." || seg === ".." ||
      seg.includes("/") || seg.includes("\0")) {
    throw err("EXDEV", `path segment escapes root: ${JSON.stringify(seg)}`);
  }
}

// Walks every segment but the last, refusing symlinks, and returns the full
// path of the leaf (which the caller opens or stats with its own semantics).
async function walk(rootFd, segments) {
  const segs = [...segments];
  segs.forEach(checkSegment);
  let cur = rootPath(rootFd);
  for (let i = 0; i < segs.length - 1; i++) {
    cur = path.join(cur, segs[i]);
    const st = await fsp.lstat(cur);
    if (st.isSymbolicLink()) throw err("ELOOP", `symlink in path: ${segs.slice(0, i + 1).join("/")}`);
    if (!st.isDirectory()) throw err("ENOTDIR", `not a directory: ${segs.slice(0, i + 1).join("/")}`);
  }
  return segs.length === 0 ? cur : path.join(cur, segs[segs.length - 1]);
}

function split(ns) {
  return { sec: Number(ns / 1000000000n), nsec: Number(ns % 1000000000n) };
}

function statShape(st) {
  const a = split(st.atimeNs), m = split(st.mtimeNs), c = split(st.ctimeNs), b = split(st.birthtimeNs);
  return {
    dev: Number(st.dev), ino: Number(st.ino), mode: Number(st.mode), nlink: Number(st.nlink),
    uid: Number(st.uid), gid: Number(st.gid), rdev: Number(st.rdev), size: Number(st.size),
    blksize: Number(st.blksize), blocks: Number(st.blocks),
    atimeSec: a.sec, atimeNsec: a.nsec, mtimeSec: m.sec, mtimeNsec: m.nsec,
    ctimeSec: c.sec, ctimeNsec: c.nsec, birthtimeSec: b.sec, birthtimeNsec: b.nsec,
    isSymbolicLink: st.isSymbolicLink(), isDirectory: st.isDirectory(), isFile: st.isFile(),
  };
}

async function realRoot(rootFd) {
  return fsp.realpath(rootPath(rootFd));
}

async function insideRoot(rootFd, p) {
  const root = await realRoot(rootFd);
  const real = await fsp.realpath(p);
  return real === root || real.startsWith(root.endsWith("/") ? root : root + "/");
}

// This app.asar is the Windows bundle, so a few Windows calls run on every
// platform and assume the binding has them (`native?.readRegistryValues(...)`
// with no further check). These answer the way an empty registry or an idle
// system would; everything else stays undefined so its feature switches off.
const ERROR_FILE_NOT_FOUND = 2;
const windowsAnswers = {
  readRegistryValues: () => [],
  registryKeyReadError: () => ERROR_FILE_NOT_FOUND,
  enumRegistryValues: () => [],
  enumRegistrySubkeys: () => [],
  getWindowsElevationType: () => null,
  hasDialogToFocus: () => false,
  isActiveWindowUnderDialog: () => false,
  focusDialogOverActiveWindow: () => false,
  closeDialogOverActiveWindow: () => false,
  flashDialogOverActiveWindow: () => {},
  readProcessFootprints: async (pids) => pids.map(() => null),
  readThreadWaits: async (pids) => pids.map(() => null),
  readMainThreadStack: async () => null,
  subscribeNetworkCost: () => () => {},
};

module.exports = {
  ...windowsAnswers,

  async openRootDir(dir) {
    return openFd(dir, C.O_RDONLY | C.O_DIRECTORY);
  },

  async openBeneath(rootFd, segments, flags, mode) {
    const leaf = await walk(rootFd, segments);
    return openFd(leaf, flags | C.O_NOFOLLOW, mode ?? 0o600);
  },

  // Confirms the open fd is still the file the name points at, with one link.
  async verifyLeafBeneath(rootFd, segments, fd) {
    const leaf = await walk(rootFd, segments);
    const [byName, byFd] = await Promise.all([
      fsp.lstat(leaf, { bigint: true }),
      new Promise((res, rej) => fs.fstat(fd, { bigint: true }, (e, s) => (e ? rej(e) : res(s)))),
    ]);
    if (!byFd.isFile()) return;
    if (byFd.nlink > 1n) throw err("EMLINK", `handle-links:${byFd.nlink}`);
    if (byName.isSymbolicLink() || !byName.isFile()) throw err("EMLINK", "name-not-regular");
    if (byName.dev !== byFd.dev || byName.ino !== byFd.ino) throw err("EMLINK", "name-other");
    if (byName.nlink !== 1n) throw err("EMLINK", byName.nlink === 0n ? "name-gone" : `name-links:${byName.nlink}`);
  },

  async statBeneath(rootFd, segments) {
    const leaf = await walk(rootFd, segments);
    if (!(await insideRoot(rootFd, leaf))) throw err("EXDEV", "symlink leaves root");
    return statShape(await fsp.stat(leaf, { bigint: true }));
  },

  async lstatBeneath(rootFd, segments) {
    return statShape(await fsp.lstat(await walk(rootFd, segments), { bigint: true }));
  },

  async readdirBeneath(rootFd, segments, maxEntries) {
    const dir = await walk(rootFd, segments);
    const st = await fsp.lstat(dir);
    if (st.isSymbolicLink()) throw err("ELOOP", "directory is a symlink");
    const all = await fsp.readdir(dir, { withFileTypes: true });
    const limit = maxEntries ?? all.length;
    const entries = all.slice(0, limit).map((d) => ({
      name: d.name, isDirectory: d.isDirectory(), isFile: d.isFile(), isSymbolicLink: d.isSymbolicLink(),
    }));
    return { entries, truncated: all.length > limit };
  },

  async mkdirBeneath(rootFd, segments, mode) {
    await fsp.mkdir(await walk(rootFd, segments), { mode: mode ?? 0o777 });
  },

  async unlinkBeneath(rootFd, segments) {
    await fsp.unlink(await walk(rootFd, segments));
  },

  async rmdirBeneath(rootFd, segments) {
    await fsp.rmdir(await walk(rootFd, segments));
  },

  async renameBeneath(rootFd, from, to) {
    await fsp.rename(await walk(rootFd, from), await walk(rootFd, to));
  },

  // rename without replacing: a hard link fails atomically when the name is
  // taken, so files use link+unlink; directories fall back to a checked rename.
  async renameBeneathOntoFreeName(rootFd, from, to) {
    const src = await walk(rootFd, from);
    const dst = await walk(rootFd, to);
    const st = await fsp.lstat(src);
    if (st.isDirectory()) {
      const taken = await fsp.lstat(dst).then(() => true, (e) => (e.code === "ENOENT" ? false : Promise.reject(e)));
      if (taken) throw err("EEXIST", `destination exists: ${to.join("/")}`);
      await fsp.rename(src, dst);
      return;
    }
    await fsp.link(src, dst);
    await fsp.unlink(src);
  },

  async linkBeneath(rootFd, from, to) {
    await fsp.link(await walk(rootFd, from), await walk(rootFd, to));
  },
};
