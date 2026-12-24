import { once } from 'node:events';
import net from 'node:net';
import type { TestContext } from 'node:test';

export async function reserveWorkerPort(t: TestContext) {
  if (process.platform !== 'linux')
    throw new Error('Worker port reservations require Linux loopback on 127.0.0.2');
  // Hold the number on a second address so parallel fixtures cannot reuse it.
  // This leaves 127.0.0.1 free for the worker, not protected from unrelated host listeners.
  const reservation = net.createServer((socket) => socket.destroy());
  reservation.listen(0, '127.0.0.2');
  await once(reservation, 'listening');
  t.after(
    () =>
      new Promise<void>((resolve, reject) =>
        reservation.close((error) => (error ? reject(error) : resolve())),
      ),
  );
  return (reservation.address() as net.AddressInfo).port;
}
