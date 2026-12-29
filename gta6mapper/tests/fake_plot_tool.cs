// A stand-in for facade-native.exe: it follows the clear-plot contract without reading any game file.
// "mode.txt" next to the program selects a failure. Every call is added to "calls.log".
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

static class FakePlotTool {
    static byte[] Resource(string text) {
        return Encoding.ASCII.GetBytes("RSC8").Concat(Encoding.UTF8.GetBytes(text)).ToArray();
    }
    static string Row(string name) {
        return name + "\t00000000000000aa\t00000000000000bb\t" + new string('c', 64) + "\n";
    }
    static int Refuse(string message) {
        byte[] line = Encoding.UTF8.GetBytes(message + "\n");
        using (Stream error = Console.OpenStandardError()) error.Write(line, 0, line.Length);
        return 1;
    }
    static int Main(string[] args) {
        string home = AppDomain.CurrentDomain.BaseDirectory;
        string file = Path.Combine(home, "mode.txt");
        string mode = File.Exists(file) ? File.ReadAllText(file).Trim() : "";
        File.AppendAllText(Path.Combine(home, "calls.log"), string.Join("|", args) + "\n");
        if (args[0] == "export-stream-facades") {
            Directory.CreateDirectory(args[4]);
            foreach (string name in new[] { "wall_a.zdr", "wall_a.zbn" }) File.WriteAllBytes(Path.Combine(args[4], name), Resource("facade " + name));
            File.WriteAllText(Path.Combine(args[4], "facades.txt"), Row("wall_a.zdr") + Row("wall_a.zbn"));
            return 0;
        }
        if (args[0].StartsWith("verify-")) {
            string stock = args[0] == "verify-stream-facades" ? args[3] : Path.Combine(args[3], "stock");
            bool edited = Directory.Exists(stock) && Directory.GetFiles(stock, "*.zmap").Length > 0;
            return mode == "verify" && edited ? Refuse("Contrôle refusé.") : 0;
        }
        if (args[0] != "clear-plot" && args[0] != "inspect-plot") return Refuse("Commande inconnue.");
        if (mode == "refuse") return Refuse("Nom de fichier inconnu dans la parcelle.");
        string[] plan = File.ReadAllText(args[3], Encoding.UTF8).Split('\n').Where(line => line != "").ToArray();
        File.Copy(args[3], Path.Combine(home, "plan.tsv"), true);
        if (plan[0] != "MAPPER_PLOT\t1") return Refuse("Plan invalide.");
        bool plot = plan.Any(line => line.StartsWith("Z\t"));
        List<string> names = mode == "empty" ? new List<string>() : new List<string> { "city_occl.zmap" };
        if (plot && mode != "empty") names.AddRange(new[] { "block_hd.zmap", "block_far.zdd", "wall_a.zdr" });
        string report = "{\"version\":1,\"lowered\":[" + (plot && mode != "leaves" ? "{\"model\":\"0D7960C3\",\"name\":\"ss_13_wall\",\"x\":101.0,\"y\":200.0,\"z\":5.0,\"plot\":\"p1\"}" : "")
            + "],\"far\":2,\"cut\":[" + (plot ? "{\"file\":\"wall_a.zdr\",\"name\":\"wall_a\",\"faces\":12}" : "") + "],\"kept\":[],\"collisions\":{\"primitives\":3},"
            + "\"occlusion\":{\"triangles\":" + (mode == "empty" ? 0 : 4) + ",\"boxes\":1},\"files\":[" + string.Join(",", names.Select(name => "{\"name\":\"" + name + "\",\"size\":9}"))
            + "],\"warnings\":[" + (plot ? "{\"code\":\"partial_far\",\"detail\":\"block_far\"}" : "") + "]}";
        if (args[0] == "inspect-plot") {
            File.WriteAllText(args[4], report);
            return 0;
        }
        if (Directory.Exists(args[4])) return Refuse("Le dossier de sortie existe.");
        Directory.CreateDirectory(args[4]);
        string rows = "";
        // A text file stands for the folders it lists.
        string[] bases = args.Skip(6).SelectMany(path => File.Exists(path) ? File.ReadAllLines(path, Encoding.UTF8).Where(line => line != "") : new[] { path }).ToArray();
        foreach (string name in names) {
            // Start from the first base folder that holds the file, as the real tool does.
            string from = bases.SelectMany(folder => Directory.GetFiles(folder, name, SearchOption.AllDirectories)).FirstOrDefault();
            string text = from == null ? "archive" : Encoding.UTF8.GetString(File.ReadAllBytes(from).Skip(4).ToArray());
            File.WriteAllBytes(Path.Combine(args[4], name), Resource(text + " + plot"));
            rows += Row(name);
        }
        File.WriteAllText(Path.Combine(args[4], "plot.txt"), rows);
        File.WriteAllText(Path.Combine(args[4], "report.json"), report);
        return 0;
    }
}
