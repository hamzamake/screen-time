using System.Diagnostics;

namespace ScreenTime;

internal static class DiscordSetup
{
    private static readonly string Folder = Path.Combine(AppContext.BaseDirectory, "discord-setup");
    private static readonly (string Name, string Branch)[] Clients =
        [("Discord", "stable"), ("DiscordPTB", "ptb"), ("DiscordCanary", "canary")];

    public static bool Available => File.Exists(Path.Combine(Folder, "Install-ScreenTime-Discord.bat"));

    public static bool HasDesktopClient => FindClients().Any();

    private static IEnumerable<(string Name, string Branch)> FindClients()
    {
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Clients.Where(client =>
        {
            string dir = Path.Combine(local, client.Name);
            return File.Exists(Path.Combine(dir, client.Name + ".exe")) || File.Exists(Path.Combine(dir, "Update.exe"));
        });
    }

    public static async Task<(bool Installed, bool Changed, string Error)> RefreshInstalledAsync()
    {
        bool installed = false, changed = false;
        var failures = new List<string>();
        foreach (var client in FindClients())
        {
            try
            {
                var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe"))
                {
                    WorkingDirectory = Folder,
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                };
                foreach (string arg in new[] { "-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
                           Path.Combine(Folder, "Install-ScreenTime-Discord.ps1"), "-Branch", client.Branch, "-RefreshInstalled" })
                    start.ArgumentList.Add(arg);

                using var process = Process.Start(start) ?? throw new InvalidOperationException("Could not start the Discord plugin updater.");
                var output = process.StandardOutput.ReadToEndAsync();
                var error = process.StandardError.ReadToEndAsync();
                await process.WaitForExitAsync().ConfigureAwait(false);
                if (process.ExitCode is 10 or 11)
                {
                    installed = true;
                    changed |= process.ExitCode == 10;
                }
                else if (process.ExitCode != 0)
                {
                    failures.Add(client.Name + ": " + ((await output.ConfigureAwait(false)) + (await error.ConfigureAwait(false))).Trim());
                }
            }
            catch (Exception ex) { failures.Add(client.Name + ": " + ex.Message); }
        }
        return (installed, changed, failures.Count == 0 ? null : string.Join(Environment.NewLine, failures));
    }

    public static void Offer(IWin32Window owner)
    {
        if (!Available)
        {
            MessageBox.Show(owner, "The Discord setup files are missing. Reinstall Screen Time to restore them.", "Discord tracking",
                MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        var detected = FindClients().ToArray();
        if (detected.Length == 0)
        {
            MessageBox.Show(owner, "Screen Time couldn't find the Discord desktop app. If you install it later, you can set up tracking from the Screen Time tray menu.",
                "Discord tracking", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return;
        }

        var skip = TaskDialogButton.Cancel;
        var choices = detected.Select(c => (Button: new TaskDialogCommandLinkButton(
            c.Branch switch { "ptb" => "Install for Discord PTB", "canary" => "Install for Discord Canary", _ => "Install for Discord" }),
            Branch: c.Branch)).ToArray();
        var page = new TaskDialogPage
        {
            Caption = "Screen Time",
            Heading = "Install Discord tracking?",
            Text = "Discord is installed. Set up the ScreenTime plugin to track time in servers, channels and calls. " +
                "Setup uses an existing Vencord source checkout and restarts Discord when it finishes.",
            DefaultButton = skip,
            Icon = TaskDialogIcon.Information,
        };
        foreach (var choice in choices) page.Buttons.Add(choice.Button);
        page.Buttons.Add(skip);
        var selected = owner == null ? TaskDialog.ShowDialog(page) : TaskDialog.ShowDialog(owner, page);
        string branch = choices.FirstOrDefault(c => c.Button == selected).Branch;
        if (branch == null) return;

        try
        {
            var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "cmd.exe"))
            {
                Arguments = $"/d /c Install-ScreenTime-Discord.bat {branch}",
                WorkingDirectory = Folder,
                UseShellExecute = false,
            };
            Process.Start(start)?.Dispose();
        }
        catch (Exception ex)
        {
            MessageBox.Show(owner, "Could not open Discord setup.\n\n" + ex.Message, "Screen Time",
                MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }
}
