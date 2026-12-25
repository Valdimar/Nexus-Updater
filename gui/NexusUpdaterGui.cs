// Nexus-Updater.exe: a window on top of Nexus-Updater.ps1.
//
// Every addon is a check box; Nexus is always ticked. The window never touches your addons itself: it runs
// Nexus-Updater.ps1 (hidden) and shows what it prints.
//   -Status            -> the list: installed and latest version of every addon, your list, the updater's version
//   -Set A,B,...       -> "Install / Update": your list becomes the ticked addons; each is installed or updated
//   -SelfUpdate        -> "Update Nexus-Updater": new files from GitHub (this .exe included), then a restart
//   -Backups X         -> the Backups row: a folder, off, on or default
// So the checks, backups and rules all live in the script.
//
// Written for the C# 5 compiler that comes with Windows (.NET Framework 4.x), so build.bat needs nothing
// installed. Copyright (c) 2026, Valdimar @ Phoenix.

using System;
using System.Collections;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using System.Windows.Forms.VisualStyles;

[assembly: AssemblyTitle("Nexus-Updater")]
[assembly: AssemblyDescription("Installs and updates Valdimar's Windower addons")]
[assembly: AssemblyProduct("Nexus-Updater")]
[assembly: AssemblyCopyright("Copyright (c) 2026, Valdimar @ Phoenix")]
[assembly: AssemblyVersion("0.9.1.0")]
[assembly: AssemblyFileVersion("0.9.1.0")]

namespace NexusUpdater
{
    static class Program
    {
        [DllImport("user32.dll")]
        static extern bool SetProcessDPIAware();

        [STAThread]
        static void Main(string[] args)
        {
            try { if (Environment.OSVersion.Platform == PlatformID.Win32NT && Environment.OSVersion.Version.Major >= 6) SetProcessDPIAware(); }
            catch { }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }
    }

    class AddonInfo
    {
        public string Name = "", Folder = "", Description = "", Installed, Latest, Via = "";
        public bool Required, Available, Mine;
        public List<string> Conflicts = new List<string>();

        public bool HasUpdate { get { return Installed != null && Latest != null && Util.CompareVersion(Latest, Installed) > 0; } }
    }

    static class Util
    {
        // like the script's Compare-Version: piece by piece, so 0.10 > 0.9
        public static int CompareVersion(string a, string b)
        {
            string[] pa = (a ?? "").Split('.', '-', '_');
            string[] pb = (b ?? "").Split('.', '-', '_');
            int n = Math.Max(pa.Length, pb.Length);
            for (int i = 0; i < n; i++)
            {
                int x = i < pa.Length ? Digits(pa[i]) : 0;
                int y = i < pb.Length ? Digits(pb[i]) : 0;
                if (x < y) return -1;
                if (x > y) return 1;
            }
            return 0;
        }

        static int Digits(string s)
        {
            var sb = new StringBuilder();
            foreach (char c in s) if (char.IsDigit(c)) sb.Append(c);
            int v; return int.TryParse(sb.ToString(), out v) ? v : 0;
        }

        public static string Str(IDictionary<string, object> d, string key)
        {
            object o; if (d == null || !d.TryGetValue(key, out o) || o == null) return null;
            string s = Convert.ToString(o); return s.Length == 0 ? null : s;
        }

        public static bool Bool(IDictionary<string, object> d, string key)
        {
            object o; if (d == null || !d.TryGetValue(key, out o) || o == null) return false;
            return o is bool ? (bool)o : string.Equals(Convert.ToString(o), "true", StringComparison.OrdinalIgnoreCase);
        }

        // a Windower4 folder: has "addons" inside; picking the addons folder itself works too
        public static string ResolveWindower(string p)
        {
            if (string.IsNullOrEmpty(p)) return null;
            p = p.Trim().Trim('"').TrimEnd('\\', '/');
            if (!Directory.Exists(p)) return null;
            if (string.Equals(Path.GetFileName(p), "addons", StringComparison.OrdinalIgnoreCase)) p = Path.GetDirectoryName(p);
            return Directory.Exists(Path.Combine(p, "addons")) ? p : null;
        }
    }

    class MainForm : Form
    {
        readonly string here;
        readonly string script;
        readonly string fakeStatus = Environment.GetEnvironmentVariable("NXU_FAKE_STATUS"); // for testing the window
        string windower;
        string updaterVersion = "?", latestUpdater;
        string backupDir, backupDefault;
        bool backupsOff, backupsCustom;
        bool busy, loading;
        readonly List<AddonInfo> addons = new List<AddonInfo>();

        readonly Label folderValue = new Label();
        readonly Button changeBtn = new Button();
        readonly Label updaterLabel = new Label();
        readonly Label backupValue = new Label();
        readonly CheckBox backupCheck = new CheckBox();
        readonly Button backupBtn = new Button();
        readonly LinkLabel backupDefaultLink = new LinkLabel();
        readonly Button selfBtn = new Button();
        readonly ListView list = new ListView();
        readonly Label summary = new Label();
        readonly Button allBtn = new Button();
        readonly Button noneBtn = new Button();
        readonly Button refreshBtn = new Button();
        readonly Button applyBtn = new Button();
        readonly TextBox log = new TextBox();

        static readonly Color Orange = Color.FromArgb(196, 98, 0);
        static readonly Color Green = Color.FromArgb(20, 120, 40);
        static readonly Color Grey = Color.FromArgb(120, 120, 120);

        public MainForm()
        {
            here = Path.GetDirectoryName(Application.ExecutablePath);
            script = Path.Combine(here, "Nexus-Updater.ps1");

            Text = "Nexus-Updater";
            Font = new Font("Segoe UI", 9f);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(900, 720);
            MinimumSize = new Size(640, 460);
            StartPosition = FormStartPosition.CenterScreen;
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            var root = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 6, Padding = new Padding(10) };
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // folder
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // backups
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // updater
            root.RowStyles.Add(new RowStyle(SizeType.Percent, 70f));   // addons
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));       // buttons
            root.RowStyles.Add(new RowStyle(SizeType.Percent, 30f));   // log
            Controls.Add(root);

            // Windower folder
            var top = Row();
            top.Controls.Add(new Label { Text = "Windower folder:", AutoSize = true, Anchor = AnchorStyles.Left, Font = new Font(Font, FontStyle.Bold) }, 0, 0);
            folderValue.AutoSize = true; folderValue.Anchor = AnchorStyles.Left; folderValue.AutoEllipsis = true;
            top.Controls.Add(folderValue, 1, 0);
            changeBtn.Text = "Change..."; changeBtn.AutoSize = true; changeBtn.Anchor = AnchorStyles.Right;
            changeBtn.Click += delegate { ChooseFolder(); };
            top.Controls.Add(changeBtn, 2, 0);
            root.Controls.Add(top, 0, 0);

            // backups: where old versions go before an update, or none at all
            var bk = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 5, RowCount = 1, Margin = new Padding(0, 0, 0, 4) };
            bk.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 120f));
            bk.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100f));
            bk.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            bk.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            bk.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            bk.Controls.Add(new Label { Text = "Backups:", AutoSize = true, Anchor = AnchorStyles.Left, Font = new Font(Font, FontStyle.Bold) }, 0, 0);
            backupValue.AutoSize = true; backupValue.Anchor = AnchorStyles.Left; backupValue.AutoEllipsis = true;
            bk.Controls.Add(backupValue, 1, 0);
            backupDefaultLink.Text = "use default"; backupDefaultLink.AutoSize = true; backupDefaultLink.Anchor = AnchorStyles.Right;
            backupDefaultLink.Margin = new Padding(6, 6, 6, 0); backupDefaultLink.Visible = false;
            backupDefaultLink.LinkClicked += delegate { SetBackups("default", "Backups back to the Windower folder..."); };
            bk.Controls.Add(backupDefaultLink, 2, 0);
            backupCheck.Text = "Save backups"; backupCheck.AutoSize = true; backupCheck.Anchor = AnchorStyles.Right;
            backupCheck.Margin = new Padding(6, 5, 6, 0);
            backupCheck.CheckedChanged += delegate { OnBackupCheck(); };
            bk.Controls.Add(backupCheck, 3, 0);
            backupBtn.Text = "Change..."; backupBtn.AutoSize = true; backupBtn.Anchor = AnchorStyles.Right;
            backupBtn.Click += delegate { ChooseBackupFolder(); };
            bk.Controls.Add(backupBtn, 4, 0);
            root.Controls.Add(bk, 0, 1);

            // the updater's own version
            var upd = Row();
            updaterLabel.AutoSize = true; updaterLabel.Anchor = AnchorStyles.Left; updaterLabel.ForeColor = Grey;
            upd.Controls.Add(new Label { Text = "", AutoSize = true }, 0, 0);
            upd.Controls.Add(updaterLabel, 1, 0);
            selfBtn.Text = "Update Nexus-Updater"; selfBtn.AutoSize = true; selfBtn.Anchor = AnchorStyles.Right;
            selfBtn.Click += delegate { SelfUpdate(); };
            upd.Controls.Add(selfBtn, 2, 0);
            root.Controls.Add(upd, 0, 2);

            // the addons
            list.Dock = DockStyle.Fill;
            list.View = View.Details;
            list.CheckBoxes = true;
            list.FullRowSelect = true;
            list.HideSelection = true;
            list.MultiSelect = false;
            list.HeaderStyle = ColumnHeaderStyle.Nonclickable;
            list.ShowItemToolTips = true;
            // the first column is drawn here, so Nexus's tick box can be the greyed "always on" kind;
            // the other columns and the header are drawn as usual
            list.OwnerDraw = true;
            list.DrawColumnHeader += (s, e) => { e.DrawDefault = true; };
            list.DrawItem += (s, e) => { };
            list.DrawSubItem += OnDrawSubItem;
            // two lines per row, so "What it does" can wrap: a ListView takes its row height from the small
            // image list, so an empty 1-pixel-wide image list sets it
            int rowH = TextRenderer.MeasureText("Ag", list.Font).Height * 2 + 6;
            list.SmallImageList = new ImageList { ImageSize = new Size(1, Math.Min(256, rowH)) };
            list.Columns.Add("Addon", 110);
            list.Columns.Add("Installed", 62);
            list.Columns.Add("Latest", 56);
            list.Columns.Add("Status", 125);
            list.Columns.Add("What it does", 420);
            list.ItemCheck += OnItemCheck;
            list.ItemChecked += OnItemChecked;
            list.Resize += delegate { FitLastColumn(); };
            root.Controls.Add(list, 0, 3);

            // buttons
            // Tick All | Untick All | Check For Updates | Install / Update
            var bar = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 8, RowCount = 1, Margin = new Padding(0, 6, 0, 6) };
            bar.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100f));
            for (int i = 0; i < 7; i++) bar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            summary.AutoSize = true; summary.Anchor = AnchorStyles.Left; summary.MaximumSize = new Size(480, 0);
            bar.Controls.Add(summary, 0, 0);
            allBtn.Text = "Tick All"; allBtn.AutoSize = true;
            allBtn.Click += delegate { TickAll(); };
            bar.Controls.Add(allBtn, 1, 0);
            bar.Controls.Add(Separator(), 2, 0);
            noneBtn.Text = "Untick All"; noneBtn.AutoSize = true;
            noneBtn.Click += delegate { UntickAll(); };
            bar.Controls.Add(noneBtn, 3, 0);
            bar.Controls.Add(Separator(), 4, 0);
            refreshBtn.Text = "Check For Updates"; refreshBtn.AutoSize = true;
            refreshBtn.Click += delegate { Reload(true); };
            bar.Controls.Add(refreshBtn, 5, 0);
            applyBtn.Text = "Install / Update"; applyBtn.AutoSize = true; applyBtn.Font = new Font(Font, FontStyle.Bold);
            applyBtn.Click += delegate { Apply(); };
            bar.Controls.Add(Separator(), 6, 0);
            bar.Controls.Add(applyBtn, 7, 0);
            root.Controls.Add(bar, 0, 4);

            // what the script prints
            log.Dock = DockStyle.Fill;
            log.Multiline = true;
            log.ReadOnly = true;
            log.ScrollBars = ScrollBars.Both;
            log.WordWrap = false;
            log.Font = new Font("Consolas", 9f);
            log.BackColor = Color.FromArgb(24, 24, 28);
            log.ForeColor = Color.FromArgb(220, 220, 220);
            root.Controls.Add(log, 0, 5);

            AcceptButton = applyBtn;
            Shown += delegate { Start(); };
        }

        // a thin vertical line between buttons
        static Label Separator()
        {
            return new Label { AutoSize = false, Width = 2, Height = 22, BorderStyle = BorderStyle.Fixed3D,
                Anchor = AnchorStyles.None, Margin = new Padding(6, 3, 6, 3) };
        }

        static TableLayoutPanel Row()
        {
            var t = new TableLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, ColumnCount = 3, RowCount = 1, Margin = new Padding(0, 0, 0, 4) };
            t.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 120f));
            t.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100f));
            t.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            return t;
        }

        int descWidth = 420; // narrowest width at which every description fits in two lines (set by Fill)

        void FitLastColumn()
        {
            if (list.Columns.Count < 5) return;
            int used = 0;
            for (int i = 0; i < 4; i++) used += list.Columns[i].Width;
            // leave room for the vertical scroll bar, which the list shows once it has more rows than fit
            int room = list.ClientSize.Width - used - SystemInformation.VerticalScrollBarWidth - 4;
            // wider than the window when the text needs it: the list then shows a horizontal scroll bar
            list.Columns[4].Width = Math.Max(descWidth, Math.Max(120, room));
        }

        const TextFormatFlags LineFlags = TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding;

        int TextWidth(string t) { return TextRenderer.MeasureText(t, list.Font, new Size(int.MaxValue, int.MaxValue), LineFlags).Width; }

        // splits a description into the row's two lines: as many words as fit on the first, the rest on the second
        string[] SplitTwo(string t, int width)
        {
            string[] words = (t ?? "").Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
            string first = "";
            int n = 0;
            while (n < words.Length)
            {
                string tryLine = first.Length == 0 ? words[n] : first + " " + words[n];
                if (first.Length > 0 && TextWidth(tryLine) > width) break;
                first = tryLine; n++;
            }
            return new[] { first, string.Join(" ", words, n, words.Length - n) };
        }

        // the narrowest column width at which every description fits in two lines
        int MeasureDescWidth()
        {
            int best = 200;
            foreach (ListViewItem it in list.Items)
            {
                if (it.SubItems.Count < 5) continue;
                string t = it.SubItems[4].Text;
                if (string.IsNullOrEmpty(t)) continue;
                int full = TextWidth(t);
                int lo = Math.Max(60, full / 2), hi = full;
                while (lo < hi)
                {
                    int mid = (lo + hi) / 2;
                    if (TextWidth(SplitTwo(t, mid)[1]) <= mid) hi = mid; else lo = mid + 1;
                }
                best = Math.Max(best, lo);
            }
            return Math.Min(best + 14, 1400); // + padding on both sides
        }

        // ---- start ---------------------------------------------------------------------------------
        void Start()
        {
            if (fakeStatus == null && !File.Exists(script))
            {
                MessageBox.Show(this, "Nexus-Updater.ps1 isn't next to this program.\n\nKeep Nexus-Updater.exe in the Nexus-Updater folder, with Nexus-Updater.ps1 and addons.json.",
                    "Nexus-Updater", MessageBoxButtons.OK, MessageBoxIcon.Error);
                Close();
                return;
            }
            Reload(false);
        }

        // ---- running the script --------------------------------------------------------------------
        void AppendLog(string line)
        {
            if (IsDisposed) return;
            if (InvokeRequired) { BeginInvoke(new Action<string>(AppendLog), line); return; }
            log.AppendText(line + Environment.NewLine);
        }

        void SetBusy(bool on, string what)
        {
            busy = on;
            list.Enabled = !on;
            backupCheck.Enabled = backupBtn.Enabled = backupDefaultLink.Enabled = !on && windower != null;
            changeBtn.Enabled = selfBtn.Enabled = allBtn.Enabled = noneBtn.Enabled = refreshBtn.Enabled = applyBtn.Enabled = !on;
            UseWaitCursor = on;
            if (on) { summary.ForeColor = Grey; summary.Text = what; }
        }

        string Quote(string s) { return "\"" + s.TrimEnd('\\') + "\""; }

        void RunScript(string args, string what, Action<int, List<string>> done)
        {
            if (busy) return;
            if (windower != null) args += " -Windower " + Quote(windower);
            var lines = new List<string>();
            SetBusy(true, what);
            AppendLog("> " + what);

            if (fakeStatus != null)
            {
                // test mode: no PowerShell, the status comes from a file
                if (args.Contains("-Status")) lines.Add("NXU-STATUS " + File.ReadAllText(fakeStatus));
                else AppendLog("(test mode: would run Nexus-Updater.ps1 " + args + ")");
                var t = new Timer { Interval = 300 };
                t.Tick += delegate { t.Stop(); t.Dispose(); SetBusy(false, ""); done(0, lines); };
                t.Start();
                return;
            }

            var psi = new ProcessStartInfo("powershell.exe",
                "-NoProfile -ExecutionPolicy Bypass -File " + Quote(script) + " " + args);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            psi.RedirectStandardInput = true;
            psi.StandardOutputEncoding = new UTF8Encoding(false);
            psi.StandardErrorEncoding = new UTF8Encoding(false);
            psi.WorkingDirectory = here;

            var p = new Process { StartInfo = psi, EnableRaisingEvents = true };
            p.OutputDataReceived += (s, e) =>
            {
                if (e.Data == null) return;
                lock (lines) lines.Add(e.Data);
                if (!e.Data.StartsWith("NXU-STATUS ")) AppendLog(e.Data);
            };
            p.ErrorDataReceived += (s, e) => { if (e.Data != null) AppendLog(e.Data); };
            p.Exited += (s, e) =>
            {
                p.WaitForExit(); // lets the last output lines arrive
                int code = p.ExitCode;
                p.Dispose();
                if (IsDisposed) return;
                BeginInvoke(new Action(() => { SetBusy(false, ""); done(code, lines); }));
            };
            try
            {
                p.Start();
                p.StandardInput.Close(); // the script never waits for typing
                p.BeginOutputReadLine();
                p.BeginErrorReadLine();
            }
            catch (Exception ex)
            {
                SetBusy(false, "");
                AppendLog("Couldn't start PowerShell: " + ex.Message);
                summary.ForeColor = Orange; summary.Text = "PowerShell didn't start (see below).";
            }
        }

        // ---- the list ------------------------------------------------------------------------------
        void Reload(bool again)
        {
            RunScript("-Status", again ? "Checking GitHub again..." : "Checking your addons and GitHub...", (code, lines) =>
            {
                string json = null;
                foreach (string l in lines) if (l.StartsWith("NXU-STATUS ")) json = l.Substring(11);
                if (json == null)
                {
                    summary.ForeColor = Orange;
                    summary.Text = "Couldn't read the addon list (see the messages below).";
                    return;
                }
                try { LoadStatus(json); }
                catch (Exception ex)
                {
                    AppendLog("Couldn't read the status: " + ex.Message);
                    summary.ForeColor = Orange; summary.Text = "Couldn't read the addon list.";
                    return;
                }
                Fill();
                if (windower == null) ChooseFolder();
            });
        }

        void LoadStatus(string json)
        {
            var ser = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            var d = ser.Deserialize<Dictionary<string, object>>(json);
            updaterVersion = Util.Str(d, "version") ?? "?";
            latestUpdater = Util.Str(d, "latestUpdater");
            string w = Util.Str(d, "windower");
            if (w != null) windower = w;
            backupsOff = Util.Bool(d, "backupsOff");
            backupsCustom = Util.Bool(d, "backupsCustom");
            backupDir = Util.Str(d, "backups");
            backupDefault = Util.Str(d, "backupsDefault");
            addons.Clear();
            object raw;
            if (d.TryGetValue("addons", out raw) && raw is IEnumerable)
            {
                foreach (object o in (IEnumerable)raw)
                {
                    var a = o as Dictionary<string, object>;
                    if (a == null) continue;
                    var ai = new AddonInfo
                    {
                        Name = Util.Str(a, "name") ?? "?",
                        Folder = Util.Str(a, "folder") ?? "",
                        Description = Util.Str(a, "description") ?? "",
                        Installed = Util.Str(a, "installed"),
                        Latest = Util.Str(a, "latest"),
                        Via = Util.Str(a, "via") ?? "",
                        Required = Util.Bool(a, "required"),
                        Available = Util.Bool(a, "available"),
                        Mine = Util.Bool(a, "mine"),
                    };
                    object c;
                    if (a.TryGetValue("conflicts", out c) && c is IEnumerable && !(c is string))
                        foreach (object x in (IEnumerable)c) if (x != null) ai.Conflicts.Add(Convert.ToString(x));
                    addons.Add(ai);
                }
            }
        }

        void Fill()
        {
            folderValue.Text = windower ?? "(not chosen yet)";
            folderValue.ForeColor = windower == null ? Orange : ForeColor;

            ShowBackups();

            if (latestUpdater != null && Util.CompareVersion(latestUpdater, updaterVersion) > 0)
            {
                updaterLabel.Text = "Nexus-Updater v" + updaterVersion + "  -  NEW VERSION v" + latestUpdater + " available";
                updaterLabel.ForeColor = Orange;
                updaterLabel.Font = new Font(Font, FontStyle.Bold);
            }
            else
            {
                updaterLabel.Text = "Nexus-Updater v" + updaterVersion + (latestUpdater == null ? "  (couldn't check GitHub)" : "  (latest)");
                updaterLabel.ForeColor = Grey;
                updaterLabel.Font = Font;
            }

            loading = true;
            list.BeginUpdate();
            list.Items.Clear();
            foreach (var a in addons)
            {
                var it = new ListViewItem(a.Name) { Tag = a, UseItemStyleForSubItems = false };
                it.SubItems.Add(a.Installed ?? "-");
                it.SubItems.Add(a.Latest ?? (a.Available ? "?" : "-"));
                var st = it.SubItems.Add(StatusText(a));
                st.ForeColor = StatusColor(a);
                // a required addon says "Always installed." in its own description (addons.json); add it only when missing
                string d = a.Description;
                if (a.Required && d.IndexOf("always installed", StringComparison.OrdinalIgnoreCase) < 0) d = "Always installed. " + d;
                var desc = it.SubItems.Add(d);
                desc.ForeColor = Grey;
                desc.Font = list.Font;
                it.ToolTipText = a.Name + ": " + d;
                if (!a.Available) { it.ForeColor = Grey; it.SubItems[1].ForeColor = Grey; it.SubItems[2].ForeColor = Grey; }
                if (a.Required) it.Font = new Font(list.Font, FontStyle.Bold);
                it.Checked = a.Required || a.Mine;
                list.Items.Add(it);
            }
            list.EndUpdate();
            loading = false;
            descWidth = MeasureDescWidth();
            FitLastColumn();
            UpdateSummary();
        }

        static string StatusText(AddonInfo a)
        {
            string s;
            if (!a.Available) s = "no repo yet";
            else if (a.Installed == null) s = a.Latest != null ? "not installed" : "not installed (couldn't check)";
            else if (a.Latest == null) s = "installed (couldn't check)";
            else if (a.HasUpdate) s = "update available";
            else if (Util.CompareVersion(a.Installed, a.Latest) > 0) s = "newer than GitHub";
            else s = "up to date";
            if (a.Installed != null && !a.Mine && !a.Required) s += ", not on your list";
            return s;
        }

        static Color StatusColor(AddonInfo a)
        {
            if (!a.Available) return Grey;
            if (a.HasUpdate) return Orange;
            if (a.Installed != null && a.Latest != null) return Green;
            return Grey;
        }

        void OnDrawSubItem(object sender, DrawListViewSubItemEventArgs e)
        {
            if (e.ColumnIndex == 4) { DrawDescription(e); return; }
            if (e.ColumnIndex != 0) { e.DrawDefault = true; return; }
            var a = e.Item.Tag as AddonInfo;
            bool required = a != null && a.Required;
            bool selected = e.Item.Selected && list.Focused;
            using (var b = new SolidBrush(selected ? SystemColors.Highlight : list.BackColor))
                e.Graphics.FillRectangle(b, e.Bounds);

            CheckBoxState st;
            if (required) st = CheckBoxState.CheckedDisabled;           // always installed: greyed, always ticked
            else if (!list.Enabled) st = e.Item.Checked ? CheckBoxState.CheckedDisabled : CheckBoxState.UncheckedDisabled;
            else st = e.Item.Checked ? CheckBoxState.CheckedNormal : CheckBoxState.UncheckedNormal;
            Size glyph = CheckBoxRenderer.GetGlyphSize(e.Graphics, st);
            var at = new Point(e.Bounds.Left + 3, e.Bounds.Top + (e.Bounds.Height - glyph.Height) / 2);
            CheckBoxRenderer.DrawCheckBox(e.Graphics, at, st);

            var textBox = new Rectangle(at.X + glyph.Width + 4, e.Bounds.Top, Math.Max(0, e.Bounds.Right - at.X - glyph.Width - 4), e.Bounds.Height);
            Color fore = selected ? SystemColors.HighlightText : (list.Enabled ? e.Item.ForeColor : Grey);
            TextRenderer.DrawText(e.Graphics, e.Item.Text, e.Item.Font ?? list.Font, textBox, fore,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }

        // "What it does": wrapped onto the row's two lines (the whole text stays in the hover tooltip too)
        void DrawDescription(DrawListViewSubItemEventArgs e)
        {
            bool selected = e.Item.Selected && list.Focused;
            using (var b = new SolidBrush(selected ? SystemColors.Highlight : list.BackColor))
                e.Graphics.FillRectangle(b, e.Bounds);
            var box = new Rectangle(e.Bounds.Left + 6, e.Bounds.Top + 2, Math.Max(0, e.Bounds.Width - 12), Math.Max(0, e.Bounds.Height - 4));
            Color fore = selected ? SystemColors.HighlightText : (list.Enabled ? e.SubItem.ForeColor : Grey);
            string[] lines = SplitTwo(e.SubItem.Text, box.Width);
            int lh = TextRenderer.MeasureText("Ag", list.Font, new Size(int.MaxValue, int.MaxValue), LineFlags).Height;
            int top = box.Top + Math.Max(0, (box.Height - (lines[1].Length > 0 ? 2 : 1) * lh) / 2);
            TextRenderer.DrawText(e.Graphics, lines[0], list.Font, new Rectangle(box.Left, top, box.Width, lh), fore, LineFlags | TextFormatFlags.EndEllipsis);
            if (lines[1].Length > 0)
                TextRenderer.DrawText(e.Graphics, lines[1], list.Font, new Rectangle(box.Left, top + lh, box.Width, lh), fore, LineFlags | TextFormatFlags.EndEllipsis);
        }

        void OnItemCheck(object sender, ItemCheckEventArgs e)
        {
            if (loading) return;
            var a = list.Items[e.Index].Tag as AddonInfo;
            if (a == null) return;
            if (a.Required && e.NewValue != CheckState.Checked)
            {
                e.NewValue = CheckState.Checked; // Nexus is always installed
                summary.ForeColor = Orange;
                summary.Text = a.Name + " is always installed: the other addons use it.";
                return;
            }
            if (!a.Available && a.Installed == null && e.NewValue == CheckState.Checked)
                e.NewValue = CheckState.Unchecked; // nothing to install yet
        }

        void OnItemChecked(object sender, ItemCheckedEventArgs e)
        {
            if (loading) return;
            var a = e.Item.Tag as AddonInfo;
            if (a != null && a.Required && !e.Item.Checked)
            {
                // second guard (some systems ignore the NewValue set in ItemCheck): tick it again
                ListViewItem item = e.Item;
                BeginInvoke(new Action(() =>
                {
                    loading = true; item.Checked = true; loading = false;
                    UpdateSummary();
                    summary.ForeColor = Orange;
                    summary.Text = a.Name + " is always installed: the other addons use it.";
                }));
                return;
            }
            UpdateSummary();
        }

        void UntickAll()
        {
            // everything but Nexus (required addons stay ticked); nothing changes until Install / Update
            foreach (ListViewItem it in list.Items)
            {
                var a = it.Tag as AddonInfo;
                if (a != null && !a.Required) it.Checked = false;
            }
        }

        void TickAll()
        {
            foreach (ListViewItem it in list.Items)
            {
                var a = it.Tag as AddonInfo;
                if (a != null && (a.Available || a.Installed != null)) it.Checked = true;
            }
        }

        // what "Install / Update" will do with the boxes as they are
        void Plan(out List<string> install, out List<string> update, out List<string> adopt, out List<string> drop, out List<string> ticked)
        {
            install = new List<string>(); update = new List<string>(); adopt = new List<string>();
            drop = new List<string>(); ticked = new List<string>();
            foreach (ListViewItem it in list.Items)
            {
                var a = it.Tag as AddonInfo;
                if (a == null) continue;
                bool on = it.Checked || a.Required;
                if (on)
                {
                    ticked.Add(a.Name);
                    if (a.Installed == null) install.Add(a.Name);
                    else if (a.HasUpdate) update.Add(a.Name);
                    if (!a.Mine && a.Installed != null && !a.Required) adopt.Add(a.Name);
                }
                else if (a.Mine) drop.Add(a.Name);
            }
        }

        void UpdateSummary()
        {
            List<string> install, update, adopt, drop, ticked;
            Plan(out install, out update, out adopt, out drop, out ticked);
            var parts = new List<string>();
            if (install.Count > 0) parts.Add("Install: " + string.Join(", ", install.ToArray()));
            if (update.Count > 0) parts.Add("Update: " + string.Join(", ", update.ToArray()));
            if (adopt.Count > 0) parts.Add("Add to your list: " + string.Join(", ", adopt.ToArray()));
            if (drop.Count > 0) parts.Add("Stop managing: " + string.Join(", ", drop.ToArray()) + " (files stay)");
            string note = ConflictNote(ticked);
            if (parts.Count == 0)
            {
                summary.ForeColor = Green;
                summary.Text = "Everything ticked is up to date." + (note != null ? "  " + note : "");
            }
            else
            {
                summary.ForeColor = ForeColor;
                summary.Text = string.Join("   ", parts.ToArray()) + (note != null ? "   " + note : "");
            }
        }

        string ConflictNote(List<string> ticked)
        {
            foreach (var a in addons)
            {
                if (!ticked.Contains(a.Name)) continue;
                foreach (string c in a.Conflicts)
                    if (ticked.Contains(c) && string.Compare(a.Name, c, StringComparison.OrdinalIgnoreCase) < 0)
                        return "Note: " + a.Name + " and " + c + " do the same job; run only one of them in game.";
            }
            return null;
        }

        // ---- buttons -------------------------------------------------------------------------------
        void Apply()
        {
            if (windower == null) { ChooseFolder(); return; }
            List<string> install, update, adopt, drop, ticked;
            Plan(out install, out update, out adopt, out drop, out ticked);
            var msg = new StringBuilder();
            if (install.Count > 0) msg.AppendLine("Install: " + string.Join(", ", install.ToArray()));
            if (update.Count > 0) msg.AppendLine("Update: " + string.Join(", ", update.ToArray()));
            if (adopt.Count > 0) msg.AppendLine("Add to your list: " + string.Join(", ", adopt.ToArray()));
            if (drop.Count > 0) msg.AppendLine("Stop managing: " + string.Join(", ", drop.ToArray()) + "\n    (only leaves your list: its files stay in your addons folder)");
            if (msg.Length == 0) msg.AppendLine("Everything ticked looks up to date. Check them all again and update anything newer?");
            msg.AppendLine();
            msg.AppendLine("Addons go into " + Path.Combine(windower, "addons") + ".");
            if (backupsOff) msg.AppendLine("Backups are OFF: the old versions are replaced without a copy. Your settings (data folders) are never touched.");
            else msg.AppendLine("Old versions are backed up first, into " + backupDir + ". Your settings (data folders) are never touched.");
            if (MessageBox.Show(this, msg.ToString(), "Nexus-Updater", MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) return;

            log.Clear();
            RunScript("-Set " + string.Join(",", ticked.ToArray()) + " -Yes", "Installing and updating...", (code, lines) =>
            {
                AppendLog("");
                AppendLog(code == 0 ? "Done. In game: //lua load <folder> for new addons, //nx reload all for updated ones." : "The script stopped with an error (see above).");
                Reload(true);
            });
        }

        // ---- backups ---------------------------------------------------------------------------------
        void ShowBackups()
        {
            loading = true;
            backupCheck.Checked = !backupsOff;
            loading = false;
            if (windower == null) { backupValue.Text = "(choose your Windower folder first)"; backupValue.ForeColor = Grey; backupDefaultLink.Visible = false; return; }
            if (backupsOff)
            {
                backupValue.Text = "Off: old versions are not saved before an update";
                backupValue.ForeColor = Orange;
            }
            else
            {
                backupValue.Text = (backupDir ?? backupDefault ?? "?") + (backupsCustom ? "" : "  (default)");
                backupValue.ForeColor = ForeColor;
            }
            backupDefaultLink.Visible = backupsCustom && !backupsOff;
            backupCheck.Enabled = backupBtn.Enabled = backupDefaultLink.Enabled = !busy;
        }

        void SetBackups(string value, string what)
        {
            RunScript("-Backups " + (value == "off" || value == "on" || value == "default" ? value : Quote(value)), what,
                (code, lines) => { Reload(true); });
        }

        void OnBackupCheck()
        {
            if (loading || busy) return;
            if (!backupCheck.Checked)
            {
                var r = MessageBox.Show(this, "Turn backups off?\n\nUpdates will then replace your addons without keeping a copy of the old version, so you can't go back to it. Your settings (data folders) are never touched either way.",
                    "Nexus-Updater", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning);
                if (r != DialogResult.OK) { loading = true; backupCheck.Checked = true; loading = false; return; }
                SetBackups("off", "Turning backups off...");
            }
            else SetBackups("on", "Turning backups on...");
        }

        void ChooseBackupFolder()
        {
            if (busy || windower == null) return;
            using (var d = new FolderBrowserDialog())
            {
                d.Description = "Choose where to save addon backups. Before an update, the old version of the addon is zipped here.";
                d.ShowNewFolderButton = true;
                string start = backupDir ?? backupDefault;
                if (start != null && Directory.Exists(start)) d.SelectedPath = start;
                else if (windower != null) d.SelectedPath = windower;
                if (d.ShowDialog(this) != DialogResult.OK) return;
                SetBackups(d.SelectedPath, "Saving the backup folder...");
            }
        }

        void ChooseFolder()
        {
            if (busy) return;
            using (var d = new FolderBrowserDialog())
            {
                d.Description = "Select your Windower4 folder (the one that contains \"addons\").";
                d.ShowNewFolderButton = false;
                if (windower != null) d.SelectedPath = windower;
                else
                {
                    string pf86 = Environment.GetEnvironmentVariable("ProgramFiles(x86)") ?? "";
                    foreach (string g in new[] { Path.Combine(pf86, "Windower4"), Path.Combine(pf86, @"SquareEnix\Windower"),
                        @"C:\Windower4", @"D:\Windower4" })
                        if (Util.ResolveWindower(g) != null) { d.SelectedPath = g; break; }
                }
                while (true)
                {
                    if (d.ShowDialog(this) != DialogResult.OK)
                    {
                        if (windower == null) { summary.ForeColor = Orange; summary.Text = "Choose your Windower4 folder first (Change... at the top)."; }
                        return;
                    }
                    string w = Util.ResolveWindower(d.SelectedPath);
                    if (w != null) { windower = w; break; }
                    MessageBox.Show(this, "That folder has no \"addons\" folder inside it. Pick the Windower4 folder itself.",
                        "Nexus-Updater", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                }
            }
            folderValue.Text = windower; folderValue.ForeColor = ForeColor;
            Reload(true);
        }

        void SelfUpdate()
        {
            string q = latestUpdater != null && Util.CompareVersion(latestUpdater, updaterVersion) > 0
                ? "Update Nexus-Updater from v" + updaterVersion + " to v" + latestUpdater + "?\n\nIts old files are backed up first (updater-backups), and it restarts when done."
                : "Nexus-Updater v" + updaterVersion + " looks up to date. Check GitHub and put its files back anyway?";
            if (MessageBox.Show(this, q, "Nexus-Updater", MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) return;
            log.Clear();
            RunScript("-SelfUpdate -Yes", "Updating Nexus-Updater...", (code, lines) =>
            {
                bool changed = false;
                foreach (string l in lines) if (l.Contains("Nexus-Updater is now v")) changed = true;
                if (!changed) { Reload(true); return; }
                AppendLog("Restarting...");
                try { Process.Start(Application.ExecutablePath); Close(); }
                catch (Exception ex) { AppendLog("Couldn't restart: " + ex.Message + ". Close this window and open Nexus-Updater.exe again."); }
            });
        }
    }
}
