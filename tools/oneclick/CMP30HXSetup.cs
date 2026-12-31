// CMP 30HX display unlock - "double-click and go" GUI installer.
//
// Put CMP30HX-Setup.exe in the repository root (next to OneClick-Install.cmd).
// After UAC, choose options and click Start. The installer looks for a
// stock CMP 30HX VBIOS dump (*30hx*.rom / *90.16.58*.rom) next to the exe,
// in the user's Desktop / Documents / Downloads; if none or several are found
// it shows a file dialog.  It then runs scripts\build_and_install.ps1 with
// output streamed into the window, and finally offers "Reboot now" /
// "Reboot later" (or shows the failure log path).
//
// Build (Windows built-in .NET Framework 4 C# compiler, no SDK):
//   C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe /nologo /optimize+ ^
//     /target:winexe /win32manifest:app.manifest /codepage:65001 ^
//     /r:System.IO.Compression.dll /r:System.IO.Compression.FileSystem.dll ^
//     /r:System.Windows.Forms.dll /r:System.Drawing.dll ^
//     /out:..\..\CMP30HX-Setup.exe CMP30HXSetup.cs
//
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Text;
using System.Windows.Forms;

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new MainForm(args));
    }
}

class MainForm : Form
{
    TextBox logBox;
    Label statusLabel;
    Button btnReboot;
    Button btnLater;
    Button btnOpenLog;
    Button btnStart;
    GroupBox grpRommel;
    CheckBox chkRommel;
    CheckBox chkPersist;
    CheckBox chkRebar;
    CheckBox chkMedia;
    CheckBox chkTpc;
    CheckBox chkGen3Efi;
    string repoDir;
    string originalExeDir;
    string vbios;
    string logFile;
    Process proc;
    bool running;
    int exitCode = -1;
    StreamWriter logWriter;
    bool rommelRequested;
    bool persistRequested;
    bool rebarRequested;
    bool mediaRequested;
    bool tpcRequested;
    bool gen3EfiRequested;
    bool bridgeStarted;
    string unlockerExePath;

    const string PackageUrl = "https://github.com/Ruobai-GIT/cmp30hx-display-community/releases/download/v1.1.0/CMP30HX-Setup-Package.zip";
    const string TagZipUrl = "https://github.com/Ruobai-GIT/cmp30hx-display-community/archive/refs/tags/v1.1.0.zip";

    public MainForm(string[] args)
    {
        repoDir = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
        originalExeDir = repoDir;
        if (args != null && args.Length > 0 && File.Exists(args[0])) vbios = args[0];

        Text = "CMP 30HX 显示解锁 + Rommel v1.1 一键安装";
        ClientSize = new Size(820, 580);
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(Size.Width, 480);
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        Label title = new Label();
        title.Text = "CMP 30HX (TU116) 显示解锁 + Rommel v1.1 桥接";
        title.Font = new Font("Microsoft YaHei UI", 14f, FontStyle.Bold);
        title.AutoSize = true;
        title.Location = new Point(18, 14);
        Controls.Add(title);

        Label sub = new Label();
        sub.Text = "不改 BIOS、不写熔丝。自动选择原厂 VBIOS 构建显示 EFI，并可同时安装 Rommel v1.1 桥接（运行时校验官方 exe）。";
        sub.AutoSize = true;
        sub.ForeColor = Color.DimGray;
        sub.Location = new Point(20, 48);
        Controls.Add(sub);

        statusLabel = new Label();
        statusLabel.Text = "请选择安装选项，确认后点击“开始安装”。";
        statusLabel.Font = new Font("Microsoft YaHei UI", 10.5f, FontStyle.Bold);
        statusLabel.AutoSize = true;
        statusLabel.Location = new Point(20, 78);
        statusLabel.ForeColor = Color.FromArgb(0, 90, 0);
        Controls.Add(statusLabel);

        grpRommel = new GroupBox();
        grpRommel.Text = "Rommel CMP 30HX Unlocker v1.1 桥接（可选，实验性组合）";
        grpRommel.Location = new Point(20, 104);
        grpRommel.Size = new Size(780, 118);
        grpRommel.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
        Controls.Add(grpRommel);

        chkRommel = new CheckBox();
        chkRommel.Text = "同时安装 Rommel v1.1 -> NOFLR 显示解锁桥接（官方 CMP30HXUnlocker-v1.1.exe 在运行时校验/下载）";
        chkRommel.Location = new Point(14, 22);
        chkRommel.Size = new Size(745, 22);
        chkRommel.Checked = true;
        chkRommel.CheckedChanged += delegate { UpdateRommelControls(); };
        grpRommel.Controls.Add(chkRommel);

        chkPersist = new CheckBox();
        chkPersist.Text = "持久化到 BootOrder（首次测试请勿勾选）";
        chkPersist.Location = new Point(28, 46);
        chkPersist.Size = new Size(360, 22);
        chkPersist.Checked = false;
        grpRommel.Controls.Add(chkPersist);

        chkRebar = new CheckBox();
        chkRebar.Text = "8 GiB ReBAR";
        chkRebar.Location = new Point(400, 46);
        chkRebar.Size = new Size(170, 22);
        chkRebar.Checked = false;
        grpRommel.Controls.Add(chkRebar);

        chkMedia = new CheckBox();
        chkMedia.Text = "媒体 NVDEC/NVENC";
        chkMedia.Location = new Point(580, 46);
        chkMedia.Size = new Size(180, 22);
        chkMedia.Checked = false;
        grpRommel.Controls.Add(chkMedia);

        chkTpc = new CheckBox();
        chkTpc.Text = "24 SM TPC";
        chkTpc.Location = new Point(28, 70);
        chkTpc.Size = new Size(160, 22);
        chkTpc.Checked = false;
        grpRommel.Controls.Add(chkTpc);

        chkGen3Efi = new CheckBox();
        chkGen3Efi.Text = "EFI 内 Gen3";
        chkGen3Efi.Location = new Point(200, 70);
        chkGen3Efi.Size = new Size(180, 22);
        chkGen3Efi.Checked = false;
        grpRommel.Controls.Add(chkGen3Efi);

        Label rommelNote = new Label();
        rommelNote.Text = "默认由显示 EFI 和系统任务处理媒体、TPC 与 Gen3";
        rommelNote.ForeColor = Color.DimGray;
        rommelNote.AutoSize = true;
        rommelNote.Location = new Point(390, 72);
        grpRommel.Controls.Add(rommelNote);

        Label rommelWarn = new Label();
        rommelWarn.Text = "桥接为实验性组合，尚未实机重启验证；首次建议不勾选持久化，先用一次性 BootNext 测试。";
        rommelWarn.ForeColor = Color.FromArgb(150, 80, 0);
        rommelWarn.AutoSize = true;
        rommelWarn.Location = new Point(28, 94);
        grpRommel.Controls.Add(rommelWarn);

        UpdateRommelControls();

        logBox = new TextBox();
        logBox.Multiline = true;
        logBox.ReadOnly = true;
        logBox.ScrollBars = ScrollBars.Both;
        logBox.WordWrap = false;
        logBox.Font = new Font("Consolas", 9f);
        logBox.BackColor = Color.FromArgb(250, 250, 250);
        logBox.Location = new Point(20, 232);
        logBox.Size = new Size(780, 260);
        logBox.Anchor = AnchorStyles.Top | AnchorStyles.Bottom | AnchorStyles.Left | AnchorStyles.Right;
        logBox.Text = "只安装显示方案，请取消勾选“同时安装 Rommel v1.1”。\r\n" +
            "安装会写入 EFI 分区、注册表、计划任务和启动项，请先准备备用显示输出和恢复手段。\r\n" +
            "一次性 BootNext 只指定下次启动，不会自动撤销安装。\r\n";
        Controls.Add(logBox);

        btnStart = new Button();
        btnStart.Text = "开始安装";
        btnStart.Size = new Size(130, 38);
        btnStart.Location = new Point(20, 524);
        btnStart.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnStart.Click += delegate
        {
            btnStart.Enabled = grpRommel.Enabled = false;
            try { StartFlow(); }
            catch (Exception ex)
            {
                AppendLog(ex.Message);
                statusLabel.Text = "无法开始安装，请检查上方选项和下方日志。";
                statusLabel.ForeColor = Color.Firebrick;
            }
            finally
            {
                if (!running) btnStart.Enabled = grpRommel.Enabled = true;
            }
        };
        Controls.Add(btnStart);

        btnReboot = new Button();
        btnReboot.Text = "立即重启";
        btnReboot.Size = new Size(130, 38);
        btnReboot.Location = new Point(20, 524);
        btnReboot.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnReboot.Visible = false;
        btnReboot.Click += OnReboot;
        Controls.Add(btnReboot);

        btnLater = new Button();
        btnLater.Text = "稍后重启";
        btnLater.Size = new Size(110, 38);
        btnLater.Location = new Point(160, 524);
        btnLater.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnLater.Visible = false;
        btnLater.Click += delegate { Close(); };
        Controls.Add(btnLater);

        btnOpenLog = new Button();
        btnOpenLog.Text = "打开日志文件";
        btnOpenLog.Size = new Size(130, 38);
        btnOpenLog.Location = new Point(280, 524);
        btnOpenLog.Anchor = AnchorStyles.Bottom | AnchorStyles.Left;
        btnOpenLog.Visible = false;
        btnOpenLog.Click += delegate
        {
            try { Process.Start("notepad.exe", logFile); } catch { }
        };
        Controls.Add(btnOpenLog);

        FormClosing += delegate(object s, FormClosingEventArgs e)
        {
            if (running)
            {
                e.Cancel = true;
                statusLabel.Text = "正在安装，请等待完成（不要关闭窗口）...";
            }
        };
    }

    void AppendLog(string line)
    {
        if (logBox.TextLength > 400000) logBox.Text = logBox.Text.Substring(200000);
        logBox.AppendText(line + "\r\n");
        try { if (logWriter != null) { logWriter.WriteLine(line); logWriter.Flush(); } } catch { }
    }

    void UpdateRommelControls()
    {
        bool on = chkRommel.Checked;
        chkPersist.Enabled = on;
        chkRebar.Enabled = on;
        chkMedia.Enabled = on;
        chkTpc.Enabled = on;
        chkGen3Efi.Enabled = on;
    }

    static string FindUnlockerExe(string[] dirs)
    {
        foreach (string d in dirs)
        {
            if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
            foreach (string name in new string[] { "CMP30HXUnlocker-v1.1.exe", "CMP30HXUnlocker.exe" })
            {
                string p = Path.Combine(d, name);
                if (File.Exists(p)) return p;
            }
        }
        return null;
    }

    void LaunchPowerShell(string psCommand, string statusText)
    {
        statusLabel.Text = statusText;
        statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = "powershell.exe";
        psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -Command \"" + psCommand.Replace("\"", "\\\"") + "\"";
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.RedirectStandardInput = true;
        psi.StandardOutputEncoding = Encoding.UTF8;
        psi.StandardErrorEncoding = Encoding.UTF8;
        proc = new Process();
        proc.StartInfo = psi;
        proc.EnableRaisingEvents = true;
        proc.OutputDataReceived += delegate(object s, DataReceivedEventArgs e)
        {
            if (e.Data != null) BeginInvoke(new Action<string>(AppendLog), e.Data);
        };
        proc.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e)
        {
            if (e.Data != null) BeginInvoke(new Action<string>(AppendLog), e.Data);
        };
        proc.Exited += delegate { BeginInvoke(new Action(OnProcessExit)); };
        proc.Start();
        running = true;
        proc.BeginOutputReadLine();
        proc.BeginErrorReadLine();
    }

    void StartBridgePhase()
    {
        bridgeStarted = true;
        string bridge = Path.Combine(repoDir, @"tools\rommel-display\Install-RommelDisplayBridge.ps1");
        if (!File.Exists(bridge))
        {
            statusLabel.Text = "显示解锁已安装，但 Rommel 桥接脚本未找到";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("找不到 Rommel 桥接脚本: " + bridge);
            CompleteInstall(false, "显示解锁已安装，但 Rommel 桥接脚本未找到；请查看日志。");
            return;
        }

        string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        unlockerExePath = FindUnlockerExe(new string[] {
            originalExeDir, repoDir,
            Path.Combine(profile, "Downloads"),
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            @"D:\",
            @"C:\ProgramData\CMP30HXUnlocker"
        });

        List<string> args = new List<string>();
        if (unlockerExePath != null)
            args.Add("-UnlockerExe '" + unlockerExePath.Replace("'", "''") + "'");
        if (persistRequested) args.Add("-PersistInBootOrder");
        if (rebarRequested) args.Add("-EnableRebar");
        if (mediaRequested) args.Add("-EnableMediaUnlock");
        if (tpcRequested) args.Add("-EnableTpcUnlock");
        if (gen3EfiRequested) args.Add("-EnableGen3InEfi");

        statusLabel.Text = "显示解锁已安装，正在安装 Rommel v1.1 桥接...";
        statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
        AppendLog("");
        AppendLog("========== 开始安装 Rommel v1.1 -> 显示解锁桥接 ==========");
        AppendLog("Rommel exe: " + (unlockerExePath != null ? unlockerExePath : "(未找到，将自动下载官方 v1.1.0)"));
        AppendLog("桥接模式: " + (persistRequested ? "持久化 BootOrder" : "一次性 BootNext 测试"));
        AppendLog("");

        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" +
                       bridge.Replace("'", "''") + "' " + string.Join(" ", args.ToArray());
        LaunchPowerShell(psCmd, "正在安装 Rommel v1.1 桥接...");
    }

    static string FindRepoBuilder(string dir)
    {
        string p = Path.Combine(dir, @"scripts\build_and_install.ps1");
        return File.Exists(p) ? p : null;
    }

    bool BootstrapRepoSource()
    {
        string target = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), @"cmp-display\work\repo-package");
        try
        {
            target = Path.Combine(target, Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(target);
        }
        catch (Exception ex)
        {
            AppendLog("创建目录失败: " + ex.Message);
            return false;
        }

        string[] urls = new string[] { PackageUrl, TagZipUrl };
        string zip = Path.Combine(target, "package.zip");
        bool ok = false;
        try
        {
            ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072;
        }
        catch { }
        foreach (string url in urls)
        {
            try
            {
                AppendLog("下载: " + url);
                using (WebClient wc = new WebClient())
                {
                    wc.Headers.Add("User-Agent", "CMP30HX-Setup");
                    wc.DownloadFile(url, zip);
                }
                if (File.Exists(zip) && new FileInfo(zip).Length > 1024)
                {
                    ok = true;
                    break;
                }
            }
            catch (Exception ex)
            {
                AppendLog("下载失败: " + ex.Message);
            }
        }
        if (!ok)
        {
            AppendLog("无法下载完整安装包。");
            return false;
        }

        try
        {
            AppendLog("正在解压完整安装包...");
            using (ZipArchive archive = ZipFile.OpenRead(zip))
            {
                foreach (ZipArchiveEntry entry in archive.Entries)
                {
                    string rel = entry.FullName.Replace('/', '\\');
                    if (string.IsNullOrEmpty(entry.Name)) continue;
                    string full = Path.GetFullPath(Path.Combine(target, rel));
                    if (!full.StartsWith(target + @"\", StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("压缩包路径无效。");
                    string dir = Path.GetDirectoryName(full);
                    if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
                    entry.ExtractToFile(full, true);
                }
            }
        }
        catch (Exception ex)
        {
            AppendLog("解压失败: " + ex.Message);
            return false;
        }

        string[] candidates = new string[] { target, Path.Combine(target, "cmp30hx-display-community-main") };
        foreach (string cand in candidates)
        {
            if (File.Exists(Path.Combine(cand, @"scripts\build_and_install.ps1")))
            {
                repoDir = cand;
                AppendLog("完整安装包已就绪: " + repoDir);
                return true;
            }
        }
        try
        {
            foreach (string d in Directory.GetDirectories(target))
            {
                if (File.Exists(Path.Combine(d, @"scripts\build_and_install.ps1")))
                {
                    repoDir = d;
                    AppendLog("完整安装包已就绪: " + repoDir);
                    return true;
                }
            }
        }
        catch { }
        AppendLog("压缩包里没有找到 scripts\\build_and_install.ps1。");
        return false;
    }

    string AutoFindVbios()
    {
        List<string> dirs = new List<string>();
        dirs.Add(originalExeDir);
        try { DirectoryInfo p = Directory.GetParent(originalExeDir); if (p != null && p.Parent != null) dirs.Add(p.FullName); } catch { }
        string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        dirs.Add(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory));
        dirs.Add(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments));
        dirs.Add(Path.Combine(profile, "Downloads"));
        string[] patterns = { "*30hx*.rom", "*30hx*.bin", "*90.16.58*.rom" };
        List<string> cands = new List<string>();
        foreach (string d in dirs)
        {
            if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
            foreach (string pat in patterns)
            {
                try
                {
                    foreach (string f in Directory.GetFiles(d, pat, SearchOption.AllDirectories))
                    {
                        string name = Path.GetFileName(f).ToLowerInvariant();
                        if (name.Contains("override") || name.Contains("final") || name.Contains("var") ||
                            name.Contains("mod") || name.Contains("backup") || name.Contains("cmpunlocker") ||
                            name.Contains("gen2") || name.Contains("patched")) continue;
                        if (!cands.Contains(f)) cands.Add(f);
                    }
                }
                catch { }
                if (cands.Count > 0) break;
            }
            if (cands.Count > 0) break;
        }
        if (cands.Count == 1) return cands[0];
        // more than one: prefer "stock" in the name
        if (cands.Count > 1)
        {
            foreach (string c in cands) if (Path.GetFileName(c).ToLowerInvariant().Contains("stock")) return c;
        }
        return null;
    }

    void StartFlow()
    {
        string builder = FindRepoBuilder(repoDir);
        if (builder == null)
        {
            statusLabel.Text = "正在下载完整安装包（当前目录没有 scripts\\build_and_install.ps1）...";
            statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
            AppendLog("当前目录未找到 scripts\\build_and_install.ps1，正在下载完整安装包...");
            Refresh();
            if (!BootstrapRepoSource())
            {
                statusLabel.Text = "下载完整安装包失败，请检查网络或下载 CMP30HX-Setup-Package.zip";
                statusLabel.ForeColor = Color.Firebrick;
                AppendLog("请从 Releases 下载 CMP30HX-Setup-Package.zip，解压后双击里面的 CMP30HX-Setup.exe。");
                btnStart.Enabled = true;
                return;
            }
            builder = FindRepoBuilder(repoDir);
        }
        if (builder == null)
        {
            statusLabel.Text = "找不到 scripts\\build_and_install.ps1";
            statusLabel.ForeColor = Color.Firebrick;
            AppendLog("请把 CMP30HX-Setup.exe 放在本仓库根目录（和 OneClick-Install.cmd 同一个文件夹）再运行，或下载 CMP30HX-Setup-Package.zip。");
            AppendLog("当前目录: " + repoDir);
            btnStart.Enabled = true;
            return;
        }
        if (vbios == null || !File.Exists(vbios))
        {
            vbios = AutoFindVbios();
            if (vbios != null) AppendLog("自动找到原厂 VBIOS: " + vbios);
        }
        if (vbios == null || !File.Exists(vbios))
        {
            using (OpenFileDialog dlg = new OpenFileDialog())
            {
                dlg.Title = "选择你的 CMP 30HX 原厂 VBIOS（GPU-Z 点 Save BIOS 保存的 .rom）";
                dlg.Filter = "VBIOS dump (*.rom;*.bin)|*.rom;*.bin|All files (*.*)|*.*";
                string profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                string dl = Path.Combine(profile, "Downloads");
                dlg.InitialDirectory = Directory.Exists(dl) ? dl : profile;
                if (dlg.ShowDialog(this) != DialogResult.OK)
                {
                    statusLabel.Text = "已取消（没有选择 VBIOS）";
                    statusLabel.ForeColor = Color.DimGray;
                    btnStart.Enabled = true;
                    return;
                }
                vbios = dlg.FileName;
            }
        }
        if (!File.Exists(vbios))
        {
            statusLabel.Text = "VBIOS 文件不存在";
            statusLabel.ForeColor = Color.Firebrick;
            btnStart.Enabled = true;
            return;
        }

        rommelRequested = chkRommel.Checked;
        persistRequested = chkPersist.Checked;
        rebarRequested = chkRebar.Checked;
        mediaRequested = chkMedia.Checked;
        tpcRequested = chkTpc.Checked;
        gen3EfiRequested = chkGen3Efi.Checked;
        grpRommel.Enabled = false;

        string work = @"C:\ProgramData\cmp-display\work";
        try { Directory.CreateDirectory(work); } catch { }
        logFile = Path.Combine(work, "setup-gui-" + DateTime.Now.ToString("yyyyMMdd-HHmmss") + ".log");
        try { logWriter = new StreamWriter(logFile, false, new UTF8Encoding(false)); } catch { logWriter = null; }

        statusLabel.Text = "正在构建并安装显示解锁，请稍候（首次可能需要几分钟下载工具链）...";
        statusLabel.ForeColor = Color.FromArgb(0, 70, 160);
        AppendLog("CMP 30HX 一键安装  " + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
        AppendLog("VBIOS: " + vbios);
        AppendLog("日志 : " + logFile);
        if (rommelRequested)
        {
            AppendLog("Rommel 桥接: " + (persistRequested ? "持久化 BootOrder" : "一次性 BootNext"));
            AppendLog(String.Format("Rommel: ReBAR={0}, NVDEC/NVENC={1}, TPC={2}, EFI Gen3={3}",
                rebarRequested, mediaRequested, tpcRequested, gen3EfiRequested));
        }
        else AppendLog("仅安装显示方案，不运行 Rommel 桥接。");
        AppendLog("");

        string psCmd = "[Console]::OutputEncoding=[Text.Encoding]::UTF8; $OutputEncoding=[Text.Encoding]::UTF8; & '" +
                       builder.Replace("'", "''") + "' -StockVbios '" + vbios.Replace("'", "''") + "'";
        LaunchPowerShell(psCmd, "正在构建并安装显示解锁...");
    }

    void CompleteInstall(bool success, string summary)
    {
        try { if (logWriter != null) { logWriter.Close(); logWriter = null; } } catch { }
        statusLabel.Text = summary;
        statusLabel.ForeColor = success ? Color.FromArgb(0, 120, 0) : Color.Firebrick;
        btnStart.Visible = false;
        btnOpenLog.Visible = !string.IsNullOrEmpty(logFile);
        btnLater.Text = success ? "稍后重启" : "关闭";
        btnLater.Visible = true;
        btnReboot.Visible = success;
        btnLater.Focus();
    }

    void OnProcessExit()
    {
        running = false;
        try { exitCode = proc.ExitCode; } catch { exitCode = -1; }
        if (exitCode == 0 && rommelRequested && !bridgeStarted)
        {
            try { StartBridgePhase(); }
            catch (Exception ex)
            {
                AppendLog(ex.Message);
                CompleteInstall(false, "显示解锁已安装，但 Rommel 桥接未能启动，请查看日志。");
            }
            return;
        }
        if (bridgeStarted && exitCode != 0)
        {
            AppendLog("");
            AppendLog("显示解锁已安装；Rommel 桥接失败 (exit " + exitCode + ")。");
            AppendLog("桥接回滚：powershell -ExecutionPolicy Bypass -File tools\\rommel-display\\Uninstall-RommelDisplayBridge.ps1");
            CompleteInstall(false, "显示解锁已安装，但 Rommel 桥接失败 (exit " + exitCode + ")；请查看日志。");
            return;
        }
        if (exitCode == 0)
        {
            AppendLog("");
            AppendLog("========== INSTALL COMPLETE ==========");
            if (rommelRequested)
            {
                AppendLog("Rommel 桥接已安装（" + (persistRequested ? "持久化 BootOrder" : "一次性 BootNext 测试") + "）。");
                AppendLog("首次测试如异常：运行 tools\\rommel-display\\Uninstall-RommelDisplayBridge.ps1 回滚。");
            }
            AppendLog("重启后可用以下命令自检：");
            AppendLog("  powershell -ExecutionPolicy Bypass -File C:\\ProgramData\\cmp-display\\verify_display.ps1");
            CompleteInstall(true, rommelRequested
                ? "安装完成，重启后请验证 Rommel v1.1 → 显示解锁 → Windows。"
                : "安装完成，重启后请验证显示输出和 PCIe 速率。");
        }
        else
        {
            AppendLog("");
            AppendLog("========== DISPLAY INSTALL FAILED (exit " + exitCode + ") ==========");
            AppendLog("常见原因：没有联网（Git/Python3/Rust 工具链会自动下载，需要网络）、VBIOS 不是 CMP 30HX 90.16.58.00.21。");
            CompleteInstall(false, "显示解锁安装失败 (exit " + exitCode + ")，请查看日志。");
        }
    }

    void OnReboot(object sender, EventArgs e)
    {
        try
        {
            Process.Start(new ProcessStartInfo("shutdown.exe", "/r /t 5 /c \"CMP 30HX display unlock installed\"") { WindowStyle = ProcessWindowStyle.Hidden });
            statusLabel.Text = "5 秒后重启...";
            btnReboot.Enabled = false;
            btnLater.Enabled = false;
        }
        catch (Exception ex)
        {
            MessageBox.Show("无法执行重启: " + ex.Message + "\n请手动重启。", Text, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }
}
