import { createExecutionContext } from "cloudflare:test";
import { env } from "cloudflare:workers";
import { afterEach, expect } from "vite-plus/test";
import worker from "../src/index";
import type { LiveMessage } from "../src/liveRace";

/** The race the tests follow, unless they say otherwise. */
export const RACE_ID = "BT2627SWRLCP03SWSP";

/** Stores the race in the watcher's table, which only lets the app follow the races it watches. */
export async function watch(raceId = RACE_ID): Promise<void> {
  await env.DB.prepare(
    "INSERT INTO races (id, category, name, start_time, status, updated_at) VALUES (?1, 'SW', 'Women''s 7.5km Sprint', '2026-12-10T13:15:00Z', 'live', 0)",
  )
    .bind(raceId)
    .run();
}

/** The app's request for a WebSocket to the race. */
export const request = (raceId = RACE_ID, headers: HeadersInit = { upgrade: "websocket" }) =>
  worker.fetch(new Request(`https://server.test/v1/races/${raceId}/live`, { headers }), env, createExecutionContext());

/** The sockets a test opened, closed after it once the object answered their Close frame. */
const sockets: WebSocket[] = [];
afterEach(async () => {
  const open = sockets.splice(0).filter((socket) => socket.readyState === WebSocket.OPEN);
  await Promise.all(
    open.map((socket) => {
      const closed = new Promise((resolve) => socket.addEventListener("close", resolve));
      socket.close(1000, "Test over");
      return closed;
    }),
  );
});

/** The app's end of a WebSocket to the race, and the messages it receives. */
export async function connect(
  raceId = RACE_ID,
): Promise<{ socket: WebSocket; messages: LiveMessage[]; next: () => Promise<LiveMessage> }> {
  const response = await request(raceId);
  expect(response.status).toBe(101);
  const socket = response.webSocket!;
  sockets.push(socket);
  const messages: LiveMessage[] = [];
  const waiting: ((message: LiveMessage) => void)[] = [];
  socket.addEventListener("message", (event) => {
    const message = JSON.parse(event.data as string) as LiveMessage;
    const resolve = waiting.shift();
    if (resolve) resolve(message);
    else messages.push(message);
  });
  socket.accept();
  const next = () => {
    const message = messages.shift();
    return message ? Promise.resolve(message) : new Promise<LiveMessage>((resolve) => waiting.push(resolve));
  };
  return { socket, messages, next };
}

export const liveRace = (raceId = RACE_ID) => env.LIVE_RACE.getByName(raceId);
