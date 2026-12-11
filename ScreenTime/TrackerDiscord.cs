namespace ScreenTime;

internal sealed partial class Tracker
{
    private const long DiscordStaleMs = 10_000;

    private sealed record DiscordClient(long Seen, int AppId, int View, int Voice, int[] Peers);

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
            if (Paused || Locked)
            {
                _discordClients[pid] = new DiscordClient(now, app, 0, 0, []);
                return;
            }

            int view = _db.DiscordChannelId(snapshot.View);
            int voice = _db.DiscordChannelId(snapshot.Voice);
            int[] peers = voice == 0 ? [] : snapshot.Peers.Select(_db.DiscordPersonId).Distinct().ToArray();
            _discordClients[pid] = new DiscordClient(now, app, view, voice, peers);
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

    private void CountDiscordVoice(long now, long delta)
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
            Add(_committed, new Key(day, time.Hour, Bucket.DiscordVoice, client.Voice), delta);
            foreach (int peer in client.Peers)
                Add(_committed, new Key(day, time.Hour, Bucket.DiscordVoice, peer), delta);
        }
    }
}
