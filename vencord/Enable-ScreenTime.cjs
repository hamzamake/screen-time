const fs = require("node:fs");
const path = require("node:path");

const file = process.argv[2];
if (!fs.existsSync(file)) process.exit(0); // For new profiles the plugin defaults to enabled.

const original = fs.readFileSync(file, "utf8");
const settings = JSON.parse(original.replace(/^\uFEFF/, ""));
const plugin = settings.plugins?.ScreenTime;
if (!plugin || plugin.enabled === true) process.exit(0);
if (typeof plugin !== "object" || Array.isArray(plugin)) throw new Error("Invalid ScreenTime plugin settings");

plugin.enabled = true;
const pending = path.join(path.dirname(file), "settings.screentime-" + process.pid + ".tmp");
try {
    fs.writeFileSync(pending, JSON.stringify(settings, null, 4) + "\n", { flag: "wx" });
    if (fs.readFileSync(file, "utf8") !== original) throw new Error("Vencord settings changed during setup. Run setup again.");
    fs.renameSync(pending, file);
} finally {
    if (fs.existsSync(pending)) fs.unlinkSync(pending);
}
