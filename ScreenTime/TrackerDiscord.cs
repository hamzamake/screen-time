namespace ScreenTime;

internal sealed partial class Tracker
{
    private const long DiscordStaleMs = 10_000;

    private sealed record DiscordClient(long Seen, int AppId, int View, int Voice, int[] Peers, bool? AfkChannel, bool Speaking);

    private readonly Dictionary<uint, DiscordClient> _discordClients = new();
    private readonly HashSet<string> _discordMessages = new(StringComparer.Ordinal);
    private readonly Queue<string> _discordMessageOrder = new();

    public bool DiscordConnected
    {
        get
        {
            lock (_sync)
                return _discordClients.Values.Any(c => Environment.TickCount64 - c.Seen < DiscordStaleMs);
        }
    }

    public void UpdateDiscord(uint pid, string path, DiscordSnapshot snapshot)
    {
        lock (_sync)
        {
            if (snapshot == null)
            {
                _discordClients.Remove(pid);
                return;
            }

            int app = _db.AppId(Path.GetFileName(path), path);
            long now = Environment.TickCount64;
            if (Paused)
            {
                _discordClients[pid] = new DiscordClient(now, app, 0, 0, [], null, false);
                return;
            }

            int view = _db.DiscordChannelId(snapshot.View);
            int voice = _db.DiscordChannelId(snapshot.Voice);
            int[] peers = voice == 0 ? [] : snapshot.Peers.Select(_db.DiscordPersonId).Distinct().ToArray();
            _discordClients[pid] = new DiscordClient(now, app, view, voice, peers, snapshot.AfkChannel, snapshot.Speaking == true);
        }
    }

    public void CountDiscordMessage(DiscordMessage message)
    {
        lock (_sync)
        {
            if (Paused || Locked || _discordMessages.Contains(message.Id)) return;

            int channel = _db.DiscordChannelId(message.Channel);
            var peers = message.Peers.Select(_db.DiscordPersonId).Distinct().ToArray();
            var time = DateTime.Now;
            int day = Db.DayOf(time);
            Add(_committed, new Key(day, time.Hour, Bucket.DiscordSent, channel), 1);
            foreach (int peer in peers)
                Add(_committed, new Key(day, time.Hour, Bucket.DiscordSent, peer), 1);

            _discordMessages.Add(message.Id);
            _discordMessageOrder.Enqueue(message.Id);
            if (_discordMessageOrder.Count > 2048) _discordMessages.Remove(_discordMessageOrder.Dequeue());
        }
    }

    private void CountDiscordVoice(long now, long delta, bool idle)
    {
        if (_discordClients.Count == 0) return;

        foreach (var (pid, client) in _discordClients)
        {
            if (now - client.Seen >= DiscordStaleMs)
            {
                _discordClients.Remove(pid);
                continue;
            }
            if (delta == 0 || client.Voice == 0) continue;

            var time = DateTime.Now;
            int day = Db.DayOf(time);
            DiscordVoiceFlags flags = 0;
            if (Locked || client.AfkChannel == true || idle && !client.Speaking) flags |= DiscordVoiceFlags.Afk;
            if (client.Peers.Length == 0) flags |= DiscordVoiceFlags.Alone;
            if (client.Speaking) flags |= DiscordVoiceFlags.Speaking;

            Count(client.Voice);
            foreach (int peer in client.Peers) Count(peer);

            void Count(int id)
            {
                Add(_committed, new Key(day, time.Hour, Bucket.DiscordVoice, id), delta);
                if (client.AfkChannel != null)
                    Add(_committed, new Key(day, time.Hour, Bucket.DiscordVoiceDetail, id, (int)flags), delta);
            }
        }
    }
}
