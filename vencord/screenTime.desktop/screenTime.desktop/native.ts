/*
 * Vencord, a Discord client mod
 * Copyright (c) 2026 Vendicated and contributors
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

import type { IpcMainInvokeEvent } from "electron";
import { request } from "node:http";

export function report(event: IpcMainInvokeEvent, body: string): Promise<boolean> {
    const url = event.senderFrame?.url ?? "";
    if (!/^https:\/\/(?:discord\.com|(?:canary|ptb|development)\.discord\.com)(?:\/|$)/.test(url)
        || process.platform !== "win32" || typeof body !== "string") return Promise.resolve(false);

    const size = Buffer.byteLength(body);
    if (size > 64 * 1024) return Promise.resolve(false);
    return new Promise(resolve => {
        const req = request("http://127.0.0.1:47321/api/discord", {
            method: "POST",
            signal: AbortSignal.timeout(2000),
            headers: {
                "Content-Length": size,
                "Content-Type": "application/json",
                "X-ScreenTime-Discord": String(process.pid),
            },
        }, response => {
            response.resume();
            resolve(response.statusCode === 204);
        });
        req.on("error", () => resolve(false));
        req.end(body);
    });
}
