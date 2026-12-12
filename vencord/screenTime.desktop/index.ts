/*
 * Vencord, a Discord client mod
 * Copyright (c) 2026 Vendicated and contributors
 * SPDX-License-Identifier: GPL-3.0-or-later
 */

import definePlugin, { PluginNative } from "@utils/types";
import type { Channel, Message, MessageJSON } from "@vencord/discord-types";
import { ChannelRTCStore, ChannelStore, GuildStore, MessageStore, RTCConnectionStore, SelectedChannelStore, UserStore, VoiceStateStore } from "@webpack/common";

const Native = VencordNative.pluginHelpers.ScreenTime as PluginNative<typeof import("./native")>;

function label(id: string, name?: string | null) {
    return { id, name: name?.slice(0, 160) ?? null };
}

function person(id: string) {
    const user = UserStore?.getUser(id);
    return label(id, user?.globalName || user?.username);
}

function channelInfo(channel?: Channel) {
    if (!channel) return null;
    const guildId = channel.guild_id;
    const name = guildId
        ? channel.name && "#" + channel.name
        : channel.isDM()
            ? channel.recipients[0] && (person(channel.recipients[0]).name ?? "Direct message")
            : channel.name || channel.recipients.map(id => person(id).name).filter(Boolean).join(", ") || "Group DM";
    return {
        label: label(channel.id, name),
        guild: guildId ? label(guildId, GuildStore?.getGuild(guildId)?.name) : null,
    };
}

let interval: ReturnType<typeof setInterval> | undefined;
let scheduled: ReturnType<typeof setTimeout> | undefined;
let lastSnapshot = "";
let inFlight = Promise.resolve();
let active = false;
let heartbeatDue = false;

function send(body: string) {
    return Native.report(body).catch(() => false);
}

function update(force = false) {
    heartbeatDue ||= force;
    if (scheduled !== undefined) return;
    scheduled = setTimeout(() => {
        scheduled = undefined;
        if (!active) return;
        const force = heartbeatDue;
        heartbeatDue = false;
        // Keep snapshots in order when several Discord stores change together.
        inFlight = inFlight.then(async () => {
            if (!active) return;
            const me = UserStore?.getCurrentUser();
            const viewId = me && /^\/channels\/(?:@me|\d+)\/(\d+)(?:\/|$)/.exec(location.pathname)?.[1];
            const voiceId = me && RTCConnectionStore?.isConnected()
                ? RTCConnectionStore.getChannelId() : undefined;
            const voiceChannel = voiceId ? ChannelStore?.getChannel(voiceId) : undefined;
            const voice = channelInfo(voiceChannel);
            const voiceStates = voiceId ? VoiceStateStore?.getVoiceStatesForChannel(voiceId) : undefined;
            const peerIds = new Set(Object.keys(voiceStates ?? {}));
            if (voiceId && !voiceChannel?.guild_id) {
                for (const id of RTCConnectionStore?.getUserIds?.() ?? []) {
                    if (RTCConnectionStore.isUserConnected?.(id) !== false) peerIds.add(id);
                }
            }
            if (me) peerIds.delete(me.id);
            const peers = [...peerIds].filter(id => !UserStore?.getUser(id)?.bot).sort().slice(0, 256).map(person);
            const guildId = voiceChannel?.guild_id;
            const afkChannel = Boolean(voiceId && guildId && GuildStore?.getGuild(guildId)?.afkChannelId === voiceId);
            const speaking = Boolean(voiceId && me
                && ChannelRTCStore?.getSpeakingParticipants?.(voiceId)?.some(p => p.user?.id === me.id));
            const view = channelInfo(viewId ? ChannelStore?.getChannel(viewId) : undefined);
            const body = JSON.stringify({ snapshot: { view, voice, peers, afkChannel, speaking } });
            if ((force || body !== lastSnapshot) && await send(body)) lastSnapshot = body;
        }).catch(() => {});
    }, 0);
}

function storeChanged() {
    update();
}

function stores() {
    return [SelectedChannelStore, RTCConnectionStore, VoiceStateStore, UserStore, ChannelRTCStore];
}

export default definePlugin({
    name: "ScreenTime",
    enabledByDefault: true,
    description: "Send Discord channel, voice and sent-message stats to the local Windows Screen Time app.",
    authors: [{ name: "Screen Time", id: 0n }],

    start() {
        active = true;
        for (const store of stores()) store?.addChangeListener(storeChanged);
        update(true);
        interval = setInterval(() => update(true), 3000);
    },

    stop() {
        active = false;
        clearInterval(interval);
        clearTimeout(scheduled);
        scheduled = undefined;
        heartbeatDue = false;
        for (const store of stores()) store?.removeChangeListener(storeChanged);
        inFlight = inFlight.then(async () => {
            lastSnapshot = "";
            await send(JSON.stringify({ snapshot: null }));
        });
    },

    flux: {
        MESSAGE_CREATE({ message, optimistic }: { message: MessageJSON & Partial<Message>; optimistic?: boolean; }) {
            const me = UserStore?.getCurrentUser()?.id;
            if (!active || optimistic || !me || message.author?.id !== me || (message.type !== 0 && message.type !== 19))
                return;

            const channel = ChannelStore?.getChannel(message.channel_id);
            const info = channelInfo(channel);
            if (!channel || !info) return;

            const ids = new Set<string>();
            if (channel.isDM()) {
                for (const id of channel.recipients) ids.add(id);
            } else {
                for (const mention of (message.mentions ?? []) as (string | { id: string; })[])
                    ids.add(typeof mention === "string" ? mention : mention.id);

                if (message.type === 19) {
                    const reference = message.message_reference ?? message.messageReference;
                    const repliedTo = message.referenced_message?.author?.id
                        ?? (reference && MessageStore?.getMessage(reference.channel_id, reference.message_id)?.author?.id);
                    if (repliedTo) ids.add(repliedTo);
                }
            }
            ids.delete(me);
            const peers = [...ids].slice(0, 100).map(person);
            void send(JSON.stringify({ message: { id: message.id, channel: info, peers } }));
        },
    },
});
