// Serves the test page and module from localhost, opens it in a headless Chromium browser, and prints each test's
// result as the page posts it. Exits with 1 when any test fails or the page doesn't finish within two minutes.
//
// Usage: node run.mjs <GPUCoreWebGPUTests.wasm> <browser executable>

import { spawn } from "node:child_process";
import { once } from "node:events";
import { readFile, mkdtemp, rm } from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";

const [modulePath, browserPath] = process.argv.slice(2);
const pageDirectory = import.meta.dirname;
const files = {
    "/": [join(pageDirectory, "index.html"), "text/html"],
    "/harness.js": [join(pageDirectory, "harness.js"), "text/javascript"],
    "/webgpu.js": [join(pageDirectory, "webgpu.js"), "text/javascript"],
    "/GPUCoreWebGPUTests.wasm": [modulePath, "application/wasm"],
};

let testCount = 0;
let finishedCount = 0;
let failedCount = 0;
let finish;
const finished = new Promise((resolve) => { finish = resolve; });

// The browser's DevTools port, from the file it writes into its profile once it listens.
async function debuggingPort() {
    for (let attempt = 0; attempt < 100; attempt += 1) {
        const contents = await readFile(join(profile, "DevToolsActivePort"), "utf8").catch(() => "");
        if (contents) return contents.split("\n")[0];
        await new Promise((resolve) => setTimeout(resolve, 100));
    }

    throw new Error("The browser didn't open its DevTools port");
}

// Opens `url` in a new tab, and hands each message the page logs to `receive`.
async function openPage(url) {
    const port = await debuggingPort();
    const target = await (await fetch(`http://127.0.0.1:${port}/json/new?${url}`, { method: "PUT" })).json();
    const socket = new WebSocket(target.webSocketDebuggerUrl);
    socket.onmessage = (event) => {
        const { method, params } = JSON.parse(event.data);
        if (method !== "Runtime.consoleAPICalled") return;
        const text = params.args[0]?.value ?? "";
        if (!text.startsWith("gpucore-tests ")) return;
        const { path, body } = JSON.parse(text.slice("gpucore-tests ".length));
        receive(path, body);
    };

    await new Promise((resolve) => { socket.onopen = resolve; });
    socket.send(JSON.stringify({ id: 1, method: "Runtime.enable" }));
    return socket;
}

function receive(path, message) {
    if (path === "/adapter") console.log(`Adapter: ${message.vendor} ${message.architecture} ${message.description}`);
    if (path === "/count") testCount = message;
    if (path === "/done") finish();
    if (path !== "/result") return;

    finishedCount += 1;
    const passed = message.failures.length === 0;
    if (!passed) failedCount += 1;
    console.log(`${finishedCount}/${testCount} ${passed ? "PASS" : "FAIL"} ${message.name}`);
    for (const failure of message.failures) console.log(`    ${failure}`);
}

const server = createServer(async (request, response) => {
    const file = files[request.url];
    if (!file) return response.writeHead(404).end();
    response.writeHead(200, { "Content-Type": file[1] }).end(await readFile(file[0]));
});

await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const profile = await mkdtemp(join(tmpdir(), "gpucore-webgpu-tests-"));
const browserArguments = [
    "--headless=new",
    "--enable-unsafe-webgpu",
    "--no-first-run",
    "--disable-background-timer-throttling",
    "--disable-renderer-backgrounding",
    "--disable-backgrounding-occluded-windows",
    "--remote-debugging-port=0",
    `--user-data-dir=${profile}`,
    "about:blank",
];

const browser = spawn(browserPath, browserArguments, { stdio: "ignore" });
const page = await openPage(`http://127.0.0.1:${server.address().port}/`);
console.log("Waiting for the page, at most two minutes.");
const timeout = setTimeout(() => {
    console.log("The page didn't finish within two minutes.");
    finish();
}, 120_000);

await finished;
clearTimeout(timeout);
const completed = testCount > 0 && finishedCount >= testCount;
console.log(`${finishedCount - failedCount} of ${testCount} passed`);

page.close();
if (browser.exitCode === null && browser.signalCode === null) {
    browser.kill();
    await once(browser, "exit");
}

server.close();
await rm(profile, { recursive: true, force: true, maxRetries: 10 }).catch(() => {});
process.exit(completed && failedCount === 0 ? 0 : 1);
