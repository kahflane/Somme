//! Updates on Windows. There Somme is put in place by its installer, so an
//! update is the next release's installer: downloaded and checked like the
//! Mac's app, then run quietly once Somme has quit. Only a Somme that the
//! installer put in a folder Somme may change updates itself. Any other
//! copy, like one unzipped by hand, points at the release page.

use std::path::{Path, PathBuf};
use std::process::Stdio;

use anyhow::Context as _;
use ed25519_dalek::VerifyingKey;

use super::install::{Kind, MAX_ZIP, Plan, Swap, Way};
use super::release::Release;
use super::verify::{SIGNATURE, SUMS};

/// What the installer leaves beside Somme.exe, to take Somme out again. A
/// folder with it is one the installer made.
const UNINSTALLER: &str = "unins000.exe";
/// The downloaded installer, in the update's own folder.
pub const SETUP: &str = "Somme-setup.exe";
/// The installer's own log, beside Somme's update log.
const SETUP_LOG: &str = "setup.log";

/// The installer for `release`, as the release workflow names it.
fn setup_name(release: &Release) -> String {
    format!("Somme-{}-windows-x86_64-setup.exe", release.version)
}

/// The folder the installer put Somme in, when `exe` runs from one.
pub fn installed_folder(exe: &Path) -> Option<PathBuf> {
    let folder = exe.parent()?;
    let named = exe.file_name()?.to_str()?.eq_ignore_ascii_case("Somme.exe");
    (named && folder.join(UNINSTALLER).is_file()).then(|| folder.to_path_buf())
}

/// Whether Somme may change files in `folder`. One installed for everyone
/// on the PC is not, and its installer would ask for an administrator.
fn takes_files(folder: &Path) -> bool {
    tempfile::Builder::new().prefix(".somme-update-").tempfile_in(folder).is_ok()
}

pub(super) fn way(release: &Release, key: Option<VerifyingKey>, exe: Option<&Path>) -> Way {
    let Some(key) = key else {
        return Way::Page("This copy of Somme can't check downloads, so it won't install them itself.");
    };
    let Some(folder) = exe.and_then(installed_folder) else {
        return Way::Page("This copy of Somme wasn't put in place by its installer, so it can't replace itself.");
    };
    if !takes_files(&folder) {
        return Way::Page("Somme is installed for everyone on this PC, so it can't update itself.");
    }
    let (Some(setup), Some(sums), Some(signature)) =
        (release.asset(&setup_name(release)), release.asset(SUMS), release.asset(SIGNATURE))
    else {
        return Way::Page("This release has no signed installer for Windows.");
    };
    if setup.size > MAX_ZIP {
        return Way::Page("This release's download is too big to be Somme.");
    }
    Way::Install(Box::new(Plan {
        kind: Kind::WindowsSetup,
        bundle: folder,
        zip: setup.clone(),
        sums: sums.clone(),
        signature: signature.clone(),
        key,
    }))
}

/// `text` as a PowerShell string in single quotes. PowerShell takes the
/// curly single quotes for quotes too, so each kind is doubled.
fn quote(text: &str) -> String {
    let mut quoted = String::with_capacity(text.len() + 2);
    quoted.push('\'');
    for c in text.chars() {
        if matches!(c, '\'' | '\u{2018}' | '\u{2019}' | '\u{201A}' | '\u{201B}') {
            quoted.push(c);
        }
        quoted.push(c);
    }
    quoted.push('\'');
    quoted
}

fn quote_path(path: &Path) -> Option<String> {
    Some(quote(path.to_str()?))
}

const SCRIPT: &str = r#"# Written by Somme to finish an update. Waits for Somme to quit, runs the
# new installer quietly and, unless Somme was quit, opens it again.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$log = @LOG@
$work = @WORK@
$setup = @SETUP@
$setupLog = @SETUP_LOG@
$folder = @FOLDER@
$start = @START@
$reopen = @REOPEN@

function Say([string]$text) {
    Add-Content -LiteralPath $log -Value ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ': ' + $text)
}

function Finish([int]$code) {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    if ($reopen -eq 1) {
        Start-Process -FilePath $start -WorkingDirectory $folder
    }
    exit $code
}

try {
    Say "updating $folder"
    # Wait for Somme to quit, two minutes at most.
    $somme = Get-Process -Id @PID@ -ErrorAction SilentlyContinue
    if ($somme -and -not $somme.WaitForExit(120000)) {
        Say "Somme didn't quit, so nothing was changed."
        $reopen = 0
        Finish 1
    }
    # Somme's background helpers run from the same folder. The installer
    # replaces their files too, and Somme starts them again when it opens.
    Get-Process -Name Somme -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($folder + '\', [System.StringComparison]::OrdinalIgnoreCase) } |
        Stop-Process -Force -ErrorAction SilentlyContinue
    $installer = Start-Process -FilePath $setup -Wait -PassThru -ArgumentList @(
        '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/NOCANCEL', '/SP-', ('/LOG="' + $setupLog + '"'))
    if ($installer.ExitCode -ne 0) {
        Say ("The installer stopped with code " + $installer.ExitCode + ", so Somme wasn't updated. Its log: " + $setupLog)
        Finish 1
    }
    Say 'Updated.'
    Finish 0
} catch {
    Say ("The update stopped: " + $_.Exception.Message)
    Finish 1
}
"#;

/// The script that runs the installer once Somme quits. `start` opens
/// Somme again: with `reopen` it does, also after a failed install, so the
/// user is never left without Somme; without, as when the user quit, the
/// new Somme waits for next time. None when a folder's name isn't UTF-8.
fn script(swap: &Swap, start: &Path, reopen: bool) -> Option<String> {
    let setup_log = swap.log.with_file_name(SETUP_LOG);
    Some(
        SCRIPT
            .replace("@LOG@", &quote_path(&swap.log)?)
            .replace("@WORK@", &quote_path(&swap.work)?)
            .replace("@SETUP_LOG@", &quote_path(&setup_log)?)
            .replace("@SETUP@", &quote_path(&swap.new)?)
            .replace("@FOLDER@", &quote_path(&swap.app)?)
            .replace("@START@", &quote_path(start)?)
            .replace("@REOPEN@", if reopen { "1" } else { "0" })
            .replace("@PID@", &swap.pid.to_string()),
    )
}

/// The script as PowerShell's `-EncodedCommand`: UTF-16 in base64. A
/// command, unlike a script file, runs whatever the execution policy says.
fn encoded(script: &str) -> String {
    use base64::Engine as _;
    let bytes: Vec<u8> = script.encode_utf16().flat_map(u16::to_le_bytes).collect();
    base64::engine::general_purpose::STANDARD.encode(bytes)
}

/// Windows' own PowerShell, by its full path, so no other program named
/// like it is started.
fn powershell() -> PathBuf {
    let root = std::env::var_os("SystemRoot").map_or_else(|| PathBuf::from(r"C:\Windows"), PathBuf::from);
    root.join(r"System32\WindowsPowerShell\v1.0\powershell.exe")
}

/// PowerShell, set to run the script.
fn command(swap: &Swap, start: &Path, reopen: bool) -> anyhow::Result<std::process::Command> {
    let text = script(swap, start, reopen).context("Somme's folders have names the installer can't use.")?;
    let mut command = std::process::Command::new(powershell());
    command
        .args(["-NoProfile", "-NonInteractive", "-EncodedCommand"])
        .arg(encoded(&text));
    Ok(command)
}

/// Starts the script on its own, with no window, so it outlives Somme.
/// It gets a console with no window: PowerShell started with no console at
/// all (DETACHED_PROCESS) quits at once without running the script.
/// Somme must quit next. `start` is the Somme it opens afterwards.
pub(super) fn start(swap: &Swap, start: &Path, reopen: bool) -> anyhow::Result<std::process::Child> {
    let mut command = command(swap, start, reopen)?;
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt as _;
        const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;
        const CREATE_NO_WINDOW: u32 = 0x0800_0000;
        command.creation_flags(CREATE_NEW_PROCESS_GROUP | CREATE_NO_WINDOW);
    }
    command.spawn().context("Couldn't start the installer.")
}

#[cfg(test)]
mod tests {
    use sha2::{Digest as _, Sha256};

    use super::*;
    use crate::update::install::tests::{local, page, plan_for, release, serve};
    use crate::update::install::{Fetch, Os, prepare, way_for};
    use crate::update::release::Version;
    use crate::update::verify::{self, tests::{sign, test_key}};

    /// A folder the installer made, with Somme.exe in it.
    fn installed(at: &Path) -> PathBuf {
        let folder = at.join("Programs").join("Somme");
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join("Somme.exe"), "old").unwrap();
        std::fs::write(folder.join(UNINSTALLER), "uninstaller").unwrap();
        folder.join("Somme.exe")
    }

    const SETUP_020: &str = "Somme-0.2.0-windows-x86_64-setup.exe";

    #[test]
    fn picks_the_installer_only_when_it_is_safe() {
        let dir = tempfile::tempdir().unwrap();
        let exe = installed(dir.path());
        let key = Some(test_key().verifying_key());
        let full = release(&["Somme-0.2.0-macos-arm64.zip", SETUP_020, "Somme-0.2.0-windows-x86_64.zip", SUMS, SIGNATURE]);

        let Way::Install(plan) = way_for(&full, Os::Windows, key, Some(&exe)) else { panic!("expected install") };
        assert_eq!(plan.kind, Kind::WindowsSetup);
        assert_eq!(plan.bundle, exe.parent().unwrap());
        assert_eq!(plan.zip.name, SETUP_020);

        assert!(page(way_for(&full, Os::Windows, None, Some(&exe))).contains("can't check"));
        // Unzipped by hand: no uninstaller beside it.
        let unzipped = dir.path().join("Downloads/Somme/Somme.exe");
        std::fs::create_dir_all(unzipped.parent().unwrap()).unwrap();
        std::fs::write(&unzipped, "old").unwrap();
        assert!(page(way_for(&full, Os::Windows, key, Some(&unzipped))).contains("installer"));
        assert!(page(way_for(&full, Os::Windows, key, Some(&dir.path().join("Programs/Somme/other.exe")))).contains("installer"));
        assert!(page(way_for(&full, Os::Windows, key, None)).contains("installer"));
        // Only the installer of this very release, listed in a signed file.
        let no_setup = release(&["Somme-0.2.0-windows-x86_64.zip", SUMS, SIGNATURE]);
        assert!(page(way_for(&no_setup, Os::Windows, key, Some(&exe))).contains("no signed installer"));
        let other_version = release(&["Somme-0.1.9-windows-x86_64-setup.exe", SUMS, SIGNATURE]);
        assert!(page(way_for(&other_version, Os::Windows, key, Some(&exe))).contains("no signed installer"));
        let unsigned = release(&[SETUP_020, SUMS]);
        assert!(page(way_for(&unsigned, Os::Windows, key, Some(&exe))).contains("no signed installer"));
        let mut huge = full.clone();
        huge.assets.iter_mut().for_each(|asset| asset.size = MAX_ZIP + 1);
        assert!(page(way_for(&huge, Os::Windows, key, Some(&exe))).contains("too big"));
    }

    #[cfg(unix)]
    #[test]
    fn a_folder_somme_cant_change_means_the_release_page() {
        use std::os::unix::fs::PermissionsExt as _;
        let dir = tempfile::tempdir().unwrap();
        let exe = installed(dir.path());
        let folder = exe.parent().unwrap();
        std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o555)).unwrap();
        let full = release(&[SETUP_020, SUMS, SIGNATURE]);
        let why = page(way_for(&full, Os::Windows, Some(test_key().verifying_key()), Some(&exe)));
        std::fs::set_permissions(folder, std::fs::Permissions::from_mode(0o755)).unwrap();
        assert!(why.contains("everyone"), "{why}");
    }

    #[tokio::test]
    async fn downloads_and_checks_the_installer() {
        let dir = tempfile::tempdir().unwrap();
        let setup = b"MZ a new installer".to_vec();
        let sums = format!("{}  {SETUP_020}\n", verify::hex(&Sha256::digest(&setup)));
        let signature = sign(&test_key(), sums.as_bytes());
        let size = setup.len() as u64;
        let base = serve(vec![(SETUP_020, setup.clone()), (SUMS, sums.into_bytes()), (SIGNATURE, signature.into_bytes())]).await;
        let fetch = Fetch::with(local).unwrap();
        let mut plan = plan_for(&base, dir.path().join("Programs/Somme"), SETUP_020, size);
        plan.kind = Kind::WindowsSetup;
        let work = dir.path().join("updates/1");
        let got = prepare(&plan, Version(0, 2, 0), &work, &fetch, |_| {}).await.unwrap();
        assert_eq!(got, work.join(SETUP));
        assert_eq!(std::fs::read(&got).unwrap(), setup);

        // A different file under the same name is refused.
        let forged = b"MZ something else".to_vec();
        let base = serve(vec![(SETUP_020, forged), (SUMS, format!("{}  {SETUP_020}\n", verify::hex(&Sha256::digest(&setup))).into_bytes()), (
            SIGNATURE,
            sign(&test_key(), format!("{}  {SETUP_020}\n", verify::hex(&Sha256::digest(&setup))).as_bytes()).into_bytes(),
        )])
        .await;
        let mut plan = plan_for(&base, dir.path().join("Programs/Somme"), SETUP_020, size);
        plan.kind = Kind::WindowsSetup;
        let err = prepare(&plan, Version(0, 2, 0), &dir.path().join("updates/2"), &fetch, |_| {}).await.unwrap_err();
        assert!(err.to_string().contains("damaged"), "{err}");
    }

    #[test]
    fn script_quotes_every_path() {
        let swap = Swap {
            pid: 42,
            app: PathBuf::from(r"C:\Users\Ann's PC\AppData\Local\Programs\Somme"),
            new: PathBuf::from(r"C:\Users\Ann's PC\AppData\Roaming\app.somme.desktop\updates\1\Somme-setup.exe"),
            aside: PathBuf::new(),
            work: PathBuf::from(r"C:\Users\Ann's PC\AppData\Roaming\app.somme.desktop\updates\1"),
            // Both systems take `/` between folders, so this test runs on either.
            log: PathBuf::from("C:/Users/Ann\u{2019}s $(log)/update.log"),
        };
        let start = PathBuf::from(r"C:\Users\Ann's PC\AppData\Local\Programs\Somme\Somme.exe");
        let text = script(&swap, &start, true).unwrap();
        assert!(text.contains(r"$folder = 'C:\Users\Ann''s PC\AppData\Local\Programs\Somme'"), "{text}");
        assert!(text.contains(r"$start = 'C:\Users\Ann''s PC\AppData\Local\Programs\Somme\Somme.exe'"));
        assert!(text.contains("$log = 'C:/Users/Ann\u{2019}\u{2019}s $(log)/update.log'"));
        // Windows puts `\` before the new name, other systems `/`.
        let setup_log = swap.log.with_file_name("setup.log").to_str().unwrap().replace('\u{2019}', "\u{2019}\u{2019}");
        assert!(text.contains(&format!("$setupLog = '{setup_log}'")), "{text}");
        assert!(setup_log.starts_with("C:/Users/Ann\u{2019}\u{2019}s $(log)") && setup_log.ends_with("setup.log"));
        assert!(text.contains(r"$setup = 'C:\Users\Ann''s PC\AppData\Roaming\app.somme.desktop\updates\1\Somme-setup.exe'"));
        assert!(text.contains("Get-Process -Id 42 "));
        assert!(text.contains("$reopen = 1\n"));
        assert!(script(&swap, &start, false).unwrap().contains("$reopen = 0\n"));
        for blank in ["@LOG@", "@WORK@", "@SETUP@", "@SETUP_LOG@", "@FOLDER@", "@START@", "@REOPEN@", "@PID@"] {
            assert!(!text.contains(blank), "{blank} left in");
        }
        assert!(text.contains("'/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'"));
    }

    #[test]
    fn the_script_goes_to_powershell_as_utf16() {
        use base64::Engine as _;
        let bytes = base64::engine::general_purpose::STANDARD.decode(encoded("Say ’hi’")).unwrap();
        let units: Vec<u16> = bytes.chunks(2).map(|pair| u16::from_le_bytes([pair[0], pair[1]])).collect();
        assert_eq!(String::from_utf16(&units).unwrap(), "Say ’hi’");
        assert!(powershell().ends_with(r"System32\WindowsPowerShell\v1.0\powershell.exe"));
    }

    /// Runs the real script with PowerShell on temp folders: a fake
    /// installer that writes down how it was run and stops with `code`, a
    /// fake Somme that writes down that it opened, and a Somme that quit.
    #[cfg(windows)]
    fn run_update(dir: &Path, code: u8, reopen: bool) -> (std::process::ExitStatus, PathBuf) {
        let (swap, start) = stage(dir, code);
        let status = super::start(&swap, &start, reopen).unwrap().wait().unwrap();
        eprintln!("update.log:\n{}", std::fs::read_to_string(&swap.log).unwrap_or_default());
        (status, dir.to_path_buf())
    }

    /// The temp folders for a run: the Somme that quit, the fake installer
    /// that stops with `code`, and the fake Somme to open.
    #[cfg(windows)]
    fn stage(dir: &Path, code: u8) -> (Swap, PathBuf) {
        let folder = dir.join("Ann's Programs").join("Somme");
        std::fs::create_dir_all(&folder).unwrap();
        let work = dir.join("updates").join("1");
        std::fs::create_dir_all(&work).unwrap();
        let ran = dir.join("ran.txt");
        let setup = work.join("Somme-setup.cmd");
        std::fs::write(&setup, format!("@echo %* > \"{}\"\r\n@exit /b {code}\r\n", ran.display())).unwrap();
        let opened = dir.join("opened.txt");
        let start = dir.join("open-somme.cmd");
        std::fs::write(&start, format!("@echo opened > \"{}\"\r\n", opened.display())).unwrap();
        let mut quit = std::process::Command::new("cmd").args(["/c", "exit 0"]).spawn().unwrap();
        quit.wait().unwrap();
        let swap = Swap {
            pid: quit.id(),
            app: folder,
            new: setup,
            aside: PathBuf::new(),
            work,
            log: dir.join("updates").join("update.log"),
        };
        (swap, start)
    }

    /// The script run in plain sight, so anything PowerShell says shows.
    #[cfg(windows)]
    #[test]
    fn powershell_runs_the_script_without_a_word() {
        let dir = tempfile::tempdir().unwrap();
        let (swap, start) = stage(dir.path(), 0);
        let out = command(&swap, &start, false).unwrap().stdin(Stdio::null()).output().unwrap();
        let said = format!(
            "out: {}\nerr: {}\nlog: {}",
            String::from_utf8_lossy(&out.stdout),
            String::from_utf8_lossy(&out.stderr),
            std::fs::read_to_string(&swap.log).unwrap_or_default()
        );
        eprintln!("{said}");
        assert!(out.status.success(), "{said}");
        assert!(out.stderr.is_empty(), "{said}");
        assert!(dir.path().join("ran.txt").exists(), "{said}");
    }

    /// Waits a little for a file that a program started without waiting writes.
    #[cfg(windows)]
    fn appears(path: &Path) -> bool {
        for _ in 0..50 {
            if path.exists() {
                return true;
            }
            std::thread::sleep(std::time::Duration::from_millis(200));
        }
        false
    }

    #[cfg(windows)]
    #[test]
    fn runs_the_installer_quietly_and_opens_somme() {
        let dir = tempfile::tempdir().unwrap();
        let (status, dir) = run_update(dir.path(), 0, true);
        let log = std::fs::read_to_string(dir.join("updates/update.log")).unwrap_or_default();
        assert!(status.success(), "{log}");
        let ran = std::fs::read_to_string(dir.join("ran.txt")).unwrap();
        assert!(ran.contains("/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /NOCANCEL /SP-"), "{ran}");
        assert!(ran.contains("setup.log"), "{ran}");
        assert!(log.contains("Updated."), "{log}");
        assert!(appears(&dir.join("opened.txt")), "the new Somme opens");
        assert!(!dir.join("updates/1").exists(), "the download is gone");
    }

    #[cfg(windows)]
    #[test]
    fn a_failed_install_says_why_and_opens_somme_again() {
        let dir = tempfile::tempdir().unwrap();
        let (status, dir) = run_update(dir.path(), 3, true);
        assert!(!status.success());
        let log = std::fs::read_to_string(dir.join("updates/update.log")).unwrap();
        assert!(log.contains("code 3"), "{log}");
        assert!(appears(&dir.join("opened.txt")), "Somme opens again, the old one");
        assert!(!dir.join("updates/1").exists());
    }

    #[cfg(windows)]
    #[test]
    fn on_quit_the_installer_runs_and_nothing_opens() {
        let dir = tempfile::tempdir().unwrap();
        let (status, dir) = run_update(dir.path(), 0, false);
        assert!(status.success());
        assert!(dir.join("ran.txt").exists());
        std::thread::sleep(std::time::Duration::from_secs(2));
        assert!(!dir.join("opened.txt").exists(), "the user quit, so nothing opens");
    }
}
