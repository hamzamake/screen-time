## Discord tracking with Vencord

1. Update the Windows Screen Time app using the included ScreenTime-Discord-Setup.exe.
2. Copy the complete `screenTime.desktop` folder into `src/userplugins` in your Vencord source checkout.
3. In that checkout, run `pnpm build --dev`. If Vencord is not injected yet, run `pnpm inject` and select your Discord installation.
4. Fully quit and reopen Discord, then enable **ScreenTime** under **Vencord → Plugins**. The Screen Time dashboard's **Discord** section should show **Connector active**.

The dashboard's selected date range applies to all three Discord rankings:

- **Messages sent** ranks servers and channels by your messages. People get credit for one-to-one DMs, direct mentions and identifiable replies. A group DM message without a direct mention or reply counts toward the group, not every member.
- **Screen time** uses Screen Time's existing Windows foreground and idle tracking, split by the channel you were viewing.
- **Voice time** uses the actual Discord voice connection, including quiet or muted calls. The people ranking measures time in the same call or voice channel. With **Track background voice** enabled, the Discord app's background time also uses the connector's voice state while it is connected.

Collection starts when both the app and plugin are running. Pause and PC lock stop collection. The plugin sends activity over loopback and saves aggregated counts and durations locally. It sends names and IDs for attribution. No message text, attachments, recordings or Discord tokens are collected.

