using System.Text.Json;

namespace ScreenTime;

internal sealed record DiscordLabel(string Id, string Name)
{
    public bool IsValid => Id is { Length: >= 1 and <= 20 } && Id.All(char.IsAsciiDigit) && (Name?.Length ?? 0) <= 160;
}

internal sealed record DiscordChannel(DiscordLabel Label, DiscordLabel Guild)
{
    public bool IsValid => Label?.IsValid == true && (Guild == null || Guild.IsValid);
}

internal sealed record DiscordSnapshot(DiscordChannel View, DiscordChannel Voice, DiscordLabel[] Peers)
{
    public bool IsValid => (View == null || View.IsValid) && (Voice == null || Voice.IsValid)
        && Peers is { Length: <= 256 } && Peers.All(p => p?.IsValid == true);
}

internal sealed record DiscordMessage(string Id, DiscordChannel Channel, DiscordLabel[] Peers)
{
    public bool IsValid => new DiscordLabel(Id, null).IsValid && Channel?.IsValid == true
        && Peers is { Length: <= 100 } && Peers.All(p => p?.IsValid == true);
}

internal sealed partial class Db
{
    private enum DiscordKind { Channel, Guild, Person }
    private readonly Dictionary<(DiscordKind Kind, string Id), (int Id, string Name, int Parent)> _discordNames = new();
    private Stmt _upDiscord;

    public bool HasDiscordHistory()
    {
        lock (_lock)
        {
            using var q = _s.Prepare("SELECT 1 FROM discord_usage LIMIT 1");
            return q.Step();
        }
    }

    private void MigrateDiscord()
    {
        _s.Exec("""
            CREATE TABLE IF NOT EXISTS discord_items(
                id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, snowflake TEXT NOT NULL,
                name TEXT, parent INTEGER NOT NULL DEFAULT 0, UNIQUE(kind, snowflake)
            )
            """);
        _s.Exec("""
            CREATE TABLE IF NOT EXISTS discord_usage(
                day INTEGER NOT NULL, hour INTEGER NOT NULL, item INTEGER NOT NULL,
                viewed INTEGER NOT NULL DEFAULT 0, voice INTEGER NOT NULL DEFAULT 0, sent INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(day, hour, item)
            ) WITHOUT ROWID
            """);
    }

    private Stmt PrepareDiscordUsage() => _s.Prepare("""
        INSERT INTO discord_usage(day, hour, item, viewed, voice, sent)
        VALUES(?1, ?2, ?3, ?4, ?5, ?6)
        ON CONFLICT(day, hour, item) DO UPDATE SET
            viewed = viewed + excluded.viewed, voice = voice + excluded.voice, sent = sent + excluded.sent
        """);

    public int DiscordChannelId(DiscordChannel channel)
    {
        if (channel == null) return 0;
        lock (_lock)
        {
            int guild = channel.Guild == null ? 0 : DiscordId(DiscordKind.Guild, channel.Guild, 0);
            return DiscordId(DiscordKind.Channel, channel.Label, guild);
        }
    }

    public int DiscordPersonId(DiscordLabel person)
    {
        lock (_lock) return DiscordId(DiscordKind.Person, person, 0);
    }

    private int DiscordId(DiscordKind kind, DiscordLabel label, int parent)
    {
        var key = (kind, label.Id);
        string name = string.IsNullOrWhiteSpace(label.Name) ? null : label.Name;
        if (_discordNames.TryGetValue(key, out var cached) &&
            (name == null || cached.Name == name) && (parent == 0 || cached.Parent == parent))
            return cached.Id;

        using var q = _s.Prepare("""
            INSERT INTO discord_items(kind, snowflake, name, parent) VALUES(?1, ?2, ?3, ?4)
            ON CONFLICT(kind, snowflake) DO UPDATE SET
                name = COALESCE(excluded.name, name),
                parent = COALESCE(NULLIF(excluded.parent, 0), parent)
            RETURNING id, name, parent
            """);
        q.Bind(1, (int)kind).Bind(2, label.Id).Bind(3, name).Bind(4, parent);
        q.Step();
        var item = ((int)q.Long(0), q.Text(1), (int)q.Long(2));
        q.Step();
        _discordNames[key] = item;
        return item.Item1;
    }

    private void WriteDiscordBucket(Key key, long amount)
    {
        _upDiscord.Bind(1, key.Day).Bind(2, key.Hour).Bind(3, key.Id)
            .Bind(4, key.Kind == Bucket.DiscordView ? amount : 0)
            .Bind(5, key.Kind == Bucket.DiscordVoice ? amount : 0)
            .Bind(6, key.Kind == Bucket.DiscordSent ? amount : 0).Run();
    }

    private void WriteDiscordSummary(Utf8JsonWriter w, int from, int to, bool connected)
    {
        w.WriteStartObject("discord");
        w.WriteBoolean("connected", connected);
        w.WriteStartArray("items");
        using var q = _s.Prepare("""
            SELECT i.kind, COALESCE(i.name, i.snowflake), g.name, SUM(u.viewed), SUM(u.voice), SUM(u.sent)
            FROM discord_usage u
            JOIN discord_items i ON i.id = u.item
            LEFT JOIN discord_items g ON g.id = i.parent
            WHERE u.day BETWEEN ?1 AND ?2
            GROUP BY i.id
            UNION ALL
            SELECT g.kind, COALESCE(g.name, g.snowflake), NULL, SUM(u.viewed), SUM(u.voice), SUM(u.sent)
            FROM discord_usage u
            JOIN discord_items i ON i.id = u.item
            JOIN discord_items g ON g.id = i.parent
            WHERE u.day BETWEEN ?1 AND ?2
            GROUP BY g.id
            """);
        q.Bind(1, from).Bind(2, to);
        while (q.Step())
        {
            w.WriteStartObject();
            w.WriteString("kind", ((DiscordKind)q.Long(0)).ToString().ToLowerInvariant());
            w.WriteString("name", q.Text(1));
            if (q.Text(2) is string guild) w.WriteString("guild", guild);
            w.WriteNumber("viewed", q.Long(3));
            w.WriteNumber("voice", q.Long(4));
            w.WriteNumber("sent", q.Long(5));
            w.WriteEndObject();
        }
        w.WriteEndArray();
        w.WriteEndObject();
    }
}
