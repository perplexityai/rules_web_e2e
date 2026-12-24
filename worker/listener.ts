import fs from 'node:fs';
import os from 'node:os';

function missing(error: unknown) {
  return (error as NodeJS.ErrnoException).code === 'ENOENT';
}

// /proc/<pid>/net/tcp is shared by the network namespace, not a list of
// sockets owned by that PID. Join the listening inode to a process descriptor.
function listenerSocket(port: number) {
  const host = os.endianness() === 'LE' ? '0100007F' : '7F000001';
  const address = host + ':' + port.toString(16).toUpperCase().padStart(4, '0');
  const sockets = fs
    .readFileSync('/proc/net/tcp', 'utf8')
    .split('\n')
    .map((line) => line.trim().split(/\s+/))
    .filter((fields) => fields[1] === address && fields[3] === '0A');
  if (sockets.length !== 1 || !sockets[0][9]) throw new Error('no unique loopback listener');
  return 'socket:[' + sockets[0][9] + ']';
}

export function verifyListener(worker: number, port: number, deadline: number) {
  const expected =
    '127.0.0.1:' + port + ' must belong to worker PID ' + worker + ' or its descendants';
  const checkTime = () => {
    if (performance.now() >= deadline) throw new Error('startup timed out checking ownership');
  };
  try {
    checkTime();
    const socket = listenerSocket(port);
    const owns = (pid: number) => {
      checkTime();
      const dir = '/proc/' + pid + '/fd/';
      return fs.readdirSync(dir).some((fd) => {
        checkTime();
        try {
          return fs.readlinkSync(dir + fd) === socket;
        } catch (error) {
          // Other descriptors can close while we enumerate them.
          if (missing(error)) return false;
          throw error;
        }
      });
    };
    const tree = new Set([worker]);
    for (const pid of tree) {
      try {
        if (owns(pid)) {
          checkTime();
          return;
        }
        // Any thread of a wrapper can spawn the actual listener.
        const tasks = '/proc/' + pid + '/task/';
        for (const tid of fs.readdirSync(tasks)) {
          checkTime();
          let children;
          try {
            children = fs.readFileSync(tasks + tid + '/children', 'utf8');
          } catch (error) {
            // A secondary thread may exit between listing tasks and reading its children.
            if (tid !== String(pid) && missing(error)) continue;
            throw error;
          }
          for (const child of children.trim().split(/\s+/)) if (child) tree.add(Number(child));
        }
      } catch (error) {
        if (pid === worker || !missing(error)) throw error;
      }
    }
    // Only the failure path needs a best-effort diagnostic for an unrelated owner.
    for (const pid of [process.pid, ...fs.readdirSync('/proc').map(Number)]) {
      if (!pid || tree.has(pid)) continue;
      checkTime();
      let found;
      try {
        found = owns(pid);
      } catch (error) {
        if (!(error as NodeJS.ErrnoException).code) throw error;
      }
      if (found) throw new Error('listener PID ' + pid);
    }
    throw new Error('listener PID unreadable or gone');
  } catch (error) {
    const reason = (error as NodeJS.ErrnoException).code ? 'unreadable procfs' : 'procfs';
    throw new Error(expected + '; ' + reason + ': ' + (error as Error).message, { cause: error });
  }
}
