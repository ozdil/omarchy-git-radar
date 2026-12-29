use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::env;
use std::fs;
use std::io::{Read, Write};
use std::os::unix::io::AsRawFd;
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode, Stdio};
use std::time::{Duration, Instant};

const MAX_REPOS: usize = 20;
const MAX_DEPTH: usize = 3;
const WHOLE_SCAN_DEADLINE_MS: u64 = 2500;

const CAP_STATUS_BYTES: usize = 65536; // 64 KiB
const CAP_REV_LIST_BYTES: usize = 512;
const CAP_LOG_BYTES: usize = 2048;
const CAP_BRANCH_BYTES: usize = 512;
const MAX_GITFILE_BYTES: u64 = 4096;
const MAX_MODIFIED_LIST: usize = 12;

#[repr(C)]
struct PollFd {
    fd: i32,
    events: i16,
    revents: i16,
}

const POLLIN: i16 = 0x0001;
const POLLHUP: i16 = 0x0010;
const POLLERR: i16 = 0x0008;

const F_GETFL: i32 = 3;
const F_SETFL: i32 = 4;
const O_NONBLOCK: i32 = 2048; // 0o4000 on Linux

extern "C" {
    fn poll(fds: *mut PollFd, nfds: usize, timeout: i32) -> i32;
    fn kill(pid: i32, sig: i32) -> i32;
    fn fcntl(fd: i32, cmd: i32, arg: i32) -> i32;
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Eq)]
pub struct RepoInfo {
    pub name: String,
    pub path: String,
    pub branch: String,
    pub dirty: bool,
    pub modified_count: usize,
    pub untracked_count: usize,
    pub staged_count: usize,
    pub ahead: usize,
    pub behind: usize,
    pub last_commit: String,
    pub last_commit_author: String,
    pub last_commit_time: String,
    pub modified_files: Vec<String>,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
pub struct ScanResult {
    pub total_repos: usize,
    pub dirty_repos: usize,
    pub total_modified: usize,
    pub repos: Vec<RepoInfo>,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
pub struct StatusOutput {
    pub text: String,
    pub tooltip: String,
    pub class: String,
}

fn is_disallowed_control_or_bidi(c: char) -> bool {
    c.is_control()
        || matches!(
            c,
            '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}' | '\u{FEFF}'
        )
}

fn sanitize(s: &str, max_len: usize) -> String {
    let mut out = String::with_capacity(s.len().min(max_len));
    let mut chars = s.chars().peekable();
    let mut count = 0;

    while let Some(c) = chars.next() {
        if count >= max_len {
            break;
        }
        if c == '\x1b' {
            match chars.peek().copied() {
                // CSI sequence: ESC [ ... final byte 0x40..=0x7E
                Some('[') => {
                    chars.next();
                    for nc in chars.by_ref() {
                        if ('\x40'..='\x7e').contains(&nc) {
                            break;
                        }
                    }
                }
                // OSC sequence: ESC ] ... (BEL or ESC \)
                Some(']') => {
                    chars.next();
                    while let Some(nc) = chars.next() {
                        if nc == '\x07' {
                            break;
                        }
                        if nc == '\x1b' && chars.peek() == Some(&'\\') {
                            chars.next();
                            break;
                        }
                    }
                }
                // Generic 2-byte ESC sequence
                Some(_) => {
                    chars.next();
                }
                None => {}
            }
            continue;
        }
        if is_disallowed_control_or_bidi(c) {
            continue;
        }
        out.push(c);
        count += 1;
    }

    out
}

fn is_safe_path_str(path_str: &str) -> bool {
    !path_str.is_empty()
        && !path_str.starts_with('-')
        && !path_str.chars().any(is_disallowed_control_or_bidi)
}

fn validate_repo_path(repo_path: &Path) -> bool {
    let raw = repo_path.to_string_lossy();
    if !is_safe_path_str(&raw) {
        return false;
    }
    if let Some(name) = repo_path.file_name() {
        if name.to_string_lossy().starts_with('-') {
            return false;
        }
    }

    let canon_repo = match fs::canonicalize(repo_path) {
        Ok(p) if p.is_dir() => p,
        _ => return false,
    };
    let canon_repo_str = canon_repo.to_string_lossy();
    if !is_safe_path_str(&canon_repo_str) {
        return false;
    }

    let git_entry = canon_repo.join(".git");
    let meta = match fs::symlink_metadata(&git_entry) {
        Ok(m) => m,
        Err(_) => return false,
    };
    if meta.file_type().is_symlink() {
        return false;
    }

    if meta.is_dir() {
        return fs::canonicalize(&git_entry)
            .map(|canon_git| canon_git.starts_with(&canon_repo))
            .unwrap_or(false);
    }

    if meta.is_file() && meta.len() <= MAX_GITFILE_BYTES {
        let mut content = String::new();
        let ok = fs::File::open(&git_entry)
            .and_then(|f| f.take(MAX_GITFILE_BYTES).read_to_string(&mut content))
            .is_ok();
        if !ok {
            return false;
        }
        let target_raw = match content.trim().strip_prefix("gitdir:") {
            Some(t) => t.trim(),
            None => return false,
        };
        if !is_safe_path_str(target_raw) {
            return false;
        }
        let candidate = Path::new(target_raw);
        let resolved = if candidate.is_absolute() {
            candidate.to_path_buf()
        } else {
            canon_repo.join(candidate)
        };
        return fs::canonicalize(resolved)
            .map(|canon_git| canon_git.is_dir() && canon_git.starts_with(&canon_repo))
            .unwrap_or(false);
    }

    false
}

fn validate_action_path(raw_path: &str) -> Option<PathBuf> {
    if !is_safe_path_str(raw_path) {
        return None;
    }
    let canonical = fs::canonicalize(raw_path).ok()?;
    if !validate_repo_path(&canonical) {
        return None;
    }
    Some(canonical)
}

fn reap_process_group(child: &mut std::process::Child, pid: i32) {
    if pid > 1 {
        unsafe {
            // Signal entire process group (-pid) with SIGTERM even if direct child already exited
            kill(-pid, 15);
        }
        std::thread::sleep(Duration::from_millis(5));
        unsafe {
            // Forcefully terminate any surviving group members (including TERM-ignoring descendants)
            kill(-pid, 9);
        }
    }
    // Reap the direct child without unbounded wait
    let _ = child.wait();
}

struct ProcessGroupGuard<'a> {
    child: &'a mut std::process::Child,
    pid: i32,
    active: bool,
}

impl<'a> Drop for ProcessGroupGuard<'a> {
    fn drop(&mut self) {
        if self.active {
            reap_process_group(self.child, self.pid);
        }
    }
}

fn run_git_bounded(
    repo_path: &Path,
    args: &[&str],
    deadline: Instant,
    max_output_bytes: usize,
) -> Option<String> {
    if Instant::now() >= deadline || !validate_repo_path(repo_path) {
        return None;
    }

    let mut cmd = Command::new("git");
    cmd.current_dir(repo_path)
        .arg("--no-optional-locks")
        .args(["-c", "core.fsmonitor=false"])
        .args(["-c", "core.hooksPath=/dev/null"])
        .args(["-c", "diff.external="])
        .args(["-c", "diff.guiExternal="])
        .args(["-c", "core.pager=cat"])
        .args(["-c", "core.autocrlf=false"])
        .args(["-c", "gc.auto=0"])
        .args(["-c", "protocol.allow=never"])
        .args(args)
        .env_clear()
        .env("PATH", "/usr/bin:/bin")
        .env("LC_ALL", "C")
        .env("GIT_TERMINAL_PROMPT", "0")
        .env("GIT_OPTIONAL_LOCKS", "0")
        .env("GIT_CONFIG_NOSYSTEM", "1")
        .env("GIT_CONFIG_GLOBAL", "/dev/null")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

    if let Some(parent) = repo_path.parent() {
        cmd.env("GIT_CEILING_DIRECTORIES", parent);
    }

    cmd.process_group(0);

    let mut child = cmd.spawn().ok()?;
    let pid = child.id() as i32;
    let mut stdout = child.stdout.take()?;
    let raw_fd = stdout.as_raw_fd();

    // Ensure stdout pipe is non-blocking so reads never block indefinitely
    let nonblock_ok = unsafe {
        let flags = fcntl(raw_fd, F_GETFL, 0);
        flags >= 0 && fcntl(raw_fd, F_SETFL, flags | O_NONBLOCK) >= 0
    };
    if !nonblock_ok {
        reap_process_group(&mut child, pid);
        return None;
    }

    let mut guard = ProcessGroupGuard {
        child: &mut child,
        pid,
        active: true,
    };

    let mut buffer = Vec::new();
    let mut chunk = [0u8; 4096];
    let mut stdout_closed = false;
    let mut direct_child_exited = false;
    let mut direct_child_success = false;
    let mut overrun = false;
    let mut failed = false;

    loop {
        if Instant::now() >= deadline {
            break;
        }

        if !direct_child_exited {
            match guard.child.try_wait() {
                Ok(Some(status)) => {
                    direct_child_exited = true;
                    direct_child_success = status.success();
                }
                Ok(None) => {}
                Err(_) => {
                    failed = true;
                    break;
                }
            }
        }

        if direct_child_exited && stdout_closed {
            break;
        }

        if stdout_closed {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                break;
            }
            std::thread::sleep(Duration::from_millis(5).min(remaining));
            continue;
        }

        let now = Instant::now();
        let remaining_ms = (deadline.saturating_duration_since(now).as_millis().min(50) as i32).max(1);
        let mut pfd = PollFd {
            fd: raw_fd,
            events: POLLIN | POLLHUP | POLLERR,
            revents: 0,
        };

        let ret = unsafe { poll(&mut pfd, 1, remaining_ms) };
        if ret < 0 {
            let err = std::io::Error::last_os_error();
            if err.kind() == std::io::ErrorKind::Interrupted {
                continue;
            }
            failed = true;
            break;
        } else if ret == 0 {
            continue;
        }

        if pfd.revents & POLLIN != 0 {
            loop {
                match stdout.read(&mut chunk) {
                    Ok(0) => {
                        stdout_closed = true;
                        break;
                    }
                    Ok(n) => {
                        if buffer.len().saturating_add(n) > max_output_bytes {
                            let take = max_output_bytes.saturating_sub(buffer.len());
                            buffer.extend_from_slice(&chunk[..take]);
                            overrun = true;
                            break;
                        }
                        buffer.extend_from_slice(&chunk[..n]);
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                    Err(_) => {
                        failed = true;
                        break;
                    }
                }
            }
            if overrun || failed {
                break;
            }
        }

        if pfd.revents & (POLLHUP | POLLERR) != 0 {
            loop {
                match stdout.read(&mut chunk) {
                    Ok(0) => break,
                    Ok(n) => {
                        if buffer.len().saturating_add(n) > max_output_bytes {
                            let take = max_output_bytes.saturating_sub(buffer.len());
                            buffer.extend_from_slice(&chunk[..take]);
                            overrun = true;
                            break;
                        }
                        buffer.extend_from_slice(&chunk[..n]);
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => break,
                    Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                    Err(_) => {
                        failed = true;
                        break;
                    }
                }
            }
            stdout_closed = true;
            if overrun || failed {
                break;
            }
        }
    }

    let timed_out = Instant::now() >= deadline;
    let is_running = !direct_child_exited;

    if is_running || timed_out || overrun || failed || !direct_child_success {
        reap_process_group(guard.child, guard.pid);
        guard.active = false;
        return None;
    }

    guard.active = false;
    Some(String::from_utf8_lossy(&buffer).to_string())
}

fn scan_dir(
    dir: &Path,
    depth: usize,
    repos: &mut Vec<PathBuf>,
    seen: &mut HashSet<PathBuf>,
    deadline: Instant,
) {
    if depth > MAX_DEPTH || repos.len() >= MAX_REPOS || Instant::now() >= deadline {
        return;
    }
    if validate_repo_path(dir) {
        if let Ok(canon) = fs::canonicalize(dir) {
            if seen.insert(canon.clone()) {
                repos.push(canon);
            }
        }
        return;
    }
    if let Ok(entries) = fs::read_dir(dir) {
        for entry in entries.flatten() {
            if Instant::now() >= deadline || repos.len() >= MAX_REPOS {
                return;
            }
            if let Ok(ft) = entry.file_type() {
                if ft.is_dir() && !ft.is_symlink() {
                    let name = entry.file_name();
                    let name_str = name.to_string_lossy();
                    if name_str.starts_with('.')
                        || name_str.starts_with('-')
                        || name_str == "node_modules"
                        || name_str == "target"
                        || name_str == "vendor"
                    {
                        continue;
                    }
                    scan_dir(&entry.path(), depth + 1, repos, seen, deadline);
                }
            }
        }
    }
}

fn find_repos(deadline: Instant) -> Vec<PathBuf> {
    let mut repos = Vec::new();
    let mut seen = HashSet::new();
    if let Ok(home) = env::var("HOME") {
        let home_p = Path::new(&home);
        if !home_p.is_absolute() {
            return repos;
        }
        let roots = [
            home_p.join("Projects"),
            home_p.join("src"),
            home_p.join("Documents/antigravity"),
            home_p.join(".gemini/antigravity/scratch"),
            home_p.join(".config/omarchy/plugins"),
        ];
        for root in &roots {
            if Instant::now() >= deadline || repos.len() >= MAX_REPOS {
                break;
            }
            if root.is_dir() {
                scan_dir(root, 0, &mut repos, &mut seen, deadline);
            }
        }
    }
    repos
}

fn parse_status_porcelain_z(out_str: &str) -> (usize, usize, usize, Vec<String>) {
    let mut modified_count = 0usize;
    let mut untracked_count = 0usize;
    let mut staged_count = 0usize;
    let mut modified_files = Vec::new();

    let mut entries = out_str.split('\0');
    while let Some(entry) = entries.next() {
        if entry.len() < 4 || !entry.is_char_boundary(2) || !entry.is_char_boundary(3) {
            continue;
        }
        let status_code = &entry[0..2];
        let filename = &entry[3..];
        let mut status_bytes = status_code.bytes();
        let x = status_bytes.next().unwrap_or(b' ');
        let y = status_bytes.next().unwrap_or(b' ');

        // In porcelain -z format, rename and copy entries emit an extra NUL-separated source path
        if matches!(x, b'R' | b'C') || matches!(y, b'R' | b'C') {
            let _ = entries.next();
        }

        modified_count += 1;
        let tag = match status_code {
            "??" => {
                untracked_count += 1;
                "[NEW]"
            }
            "UU" | "AA" | "DD" | "AU" | "UA" | "DU" | "UD" => "[CNF]",
            "A " | "AM" | "AD" => {
                staged_count += 1;
                "[ADD]"
            }
            "D " => {
                staged_count += 1;
                "[DEL]"
            }
            " D" => "[DEL]",
            "M " | "MM" | "MD" | "MT" => {
                staged_count += 1;
                "[STG]"
            }
            "R " | "RM" | "C " | "CM" => {
                staged_count += 1;
                "[REN]"
            }
            " R" | " C" => "[REN]",
            " M" => "[MOD]",
            _ => "[MOD]",
        };

        if modified_files.len() < MAX_MODIFIED_LIST {
            modified_files.push(format!("{} {}", tag, sanitize(filename, 80)));
        }
    }

    if modified_count > modified_files.len() {
        let extra = modified_count - modified_files.len();
        let noun = if extra == 1 { "file" } else { "files" };
        modified_files.push(format!("... and {} more {}", extra, noun));
    }

    (modified_count, untracked_count, staged_count, modified_files)
}

fn parse_rev_list_counts(out_str: &str) -> (usize, usize) {
    let mut parts = out_str.split_whitespace();
    if let (Some(behind_s), Some(ahead_s), None) = (parts.next(), parts.next(), parts.next()) {
        let behind = behind_s.parse::<usize>().unwrap_or(0);
        let ahead = ahead_s.parse::<usize>().unwrap_or(0);
        return (ahead, behind);
    }
    (0, 0)
}

fn parse_log_output(out_str: &str) -> (String, String, String) {
    let trimmed = out_str.trim_end_matches(['\r', '\n']);
    if trimmed.is_empty() {
        return ("No commits yet".to_string(), String::new(), String::new());
    }
    let parts: Vec<&str> = trimmed.splitn(4, '\0').collect();
    if parts.len() == 4 {
        let hash = sanitize(parts[0], 16);
        let subject = sanitize(parts[1], 60);
        let last_commit = if hash.is_empty() {
            subject
        } else {
            format!("{} {}", hash, subject)
        };
        let author = sanitize(parts[2], 32);
        let rel_time = sanitize(parts[3], 32);
        return (last_commit, author, rel_time);
    }
    (sanitize(trimmed, 60), String::new(), String::new())
}

fn inspect_repo(repo_path: &Path, deadline: Instant) -> RepoInfo {
    let name = repo_path
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "repo".to_string());
    let path_str = repo_path.to_string_lossy().to_string();

    let branch = run_git_bounded(
        repo_path,
        &["branch", "--show-current"],
        deadline,
        CAP_BRANCH_BYTES,
    )
    .map(|o| sanitize(o.trim(), 80))
    .unwrap_or_else(|| "HEAD".to_string());

    let (modified_count, untracked_count, staged_count, modified_files) = run_git_bounded(
        repo_path,
        &["status", "--porcelain=v1", "-z", "--"],
        deadline,
        CAP_STATUS_BYTES,
    )
    .map(|o| parse_status_porcelain_z(&o))
    .unwrap_or((0, 0, 0, Vec::new()));

    let dirty = modified_count > 0;

    let (ahead, behind) = run_git_bounded(
        repo_path,
        &["rev-list", "--left-right", "--count", "@{upstream}...HEAD", "--"],
        deadline,
        CAP_REV_LIST_BYTES,
    )
    .map(|o| parse_rev_list_counts(&o))
    .unwrap_or((0, 0));

    let (last_commit, last_commit_author, last_commit_time) = run_git_bounded(
        repo_path,
        &["log", "-1", "--format=%h%x00%s%x00%an%x00%cr", "--"],
        deadline,
        CAP_LOG_BYTES,
    )
    .map(|o| parse_log_output(&o))
    .unwrap_or_else(|| ("No commits yet".to_string(), String::new(), String::new()));

    RepoInfo {
        name: sanitize(&name, 128),
        path: sanitize(&path_str, 4096),
        branch: if branch.is_empty() {
            "HEAD".to_string()
        } else {
            branch
        },
        dirty,
        modified_count,
        untracked_count,
        staged_count,
        ahead,
        behind,
        last_commit,
        last_commit_author,
        last_commit_time,
        modified_files,
    }
}

fn scan() -> ScanResult {
    let deadline = Instant::now() + Duration::from_millis(WHOLE_SCAN_DEADLINE_MS);
    let paths = find_repos(deadline);
    let mut repos = Vec::new();
    let mut dirty_repos = 0;
    let mut total_modified = 0;

    for p in paths {
        if Instant::now() >= deadline || repos.len() >= MAX_REPOS {
            break;
        }
        let info = inspect_repo(&p, deadline);
        if info.dirty {
            dirty_repos += 1;
            total_modified += info.modified_count;
        }
        repos.push(info);
    }

    repos.sort_by(|a, b| b.dirty.cmp(&a.dirty).then_with(|| a.name.cmp(&b.name)));

    ScanResult {
        total_repos: repos.len(),
        dirty_repos,
        total_modified,
        repos,
    }
}

fn open_terminal(canonical: &Path) -> bool {
    let dir_arg = format!("--dir={}", canonical.display());
    if Command::new("xdg-terminal-exec")
        .arg(&dir_arg)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .is_ok()
    {
        return true;
    }
    Command::new("foot")
        .arg("-D")
        .arg(canonical)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .or_else(|_| {
            Command::new("alacritty")
                .arg("--working-directory")
                .arg(canonical)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
        })
        .or_else(|_| {
            Command::new("kitty")
                .arg("--directory")
                .arg(canonical)
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .spawn()
        })
        .is_ok()
}

fn open_files(canonical: &Path) -> bool {
    Command::new("xdg-open")
        .arg("--")
        .arg(canonical)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .is_ok()
}

fn copy_via_stdin(program: &str, args: &[&str], payload: &[u8]) -> bool {
    let mut child = match Command::new(program)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
    {
        Ok(c) => c,
        Err(_) => return false,
    };

    let write_ok = if let Some(mut stdin) = child.stdin.take() {
        stdin.write_all(payload).is_ok() && stdin.flush().is_ok()
    } else {
        false
    };

    let exit_ok = child.wait().map(|s| s.success()).unwrap_or(false);
    write_ok && exit_ok
}

fn copy_to_clipboard(path_str: &str) -> bool {
    let payload = path_str.as_bytes();
    copy_via_stdin("wl-copy", &[], payload)
        || copy_via_stdin("xclip", &["-selection", "clipboard"], payload)
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().collect();

    if let Some(flag) = args.get(1).map(String::as_str) {
        match flag {
            "--open-terminal" => {
                let raw_path = match args.get(2) {
                    Some(p) => p,
                    None => {
                        eprintln!("Error: --open-terminal requires a repository path");
                        return ExitCode::FAILURE;
                    }
                };
                match validate_action_path(raw_path) {
                    Some(canonical) if open_terminal(&canonical) => return ExitCode::SUCCESS,
                    _ => {
                        eprintln!("Error: invalid repository path or terminal launch failed");
                        return ExitCode::FAILURE;
                    }
                }
            }
            "--open-files" => {
                let raw_path = match args.get(2) {
                    Some(p) => p,
                    None => {
                        eprintln!("Error: --open-files requires a repository path");
                        return ExitCode::FAILURE;
                    }
                };
                match validate_action_path(raw_path) {
                    Some(canonical) if open_files(&canonical) => return ExitCode::SUCCESS,
                    _ => {
                        eprintln!("Error: invalid repository path or file manager launch failed");
                        return ExitCode::FAILURE;
                    }
                }
            }
            "--copy-path" => {
                let raw_path = match args.get(2) {
                    Some(p) => p,
                    None => {
                        eprintln!("Error: --copy-path requires a repository path");
                        return ExitCode::FAILURE;
                    }
                };
                match validate_action_path(raw_path) {
                    Some(canonical) if copy_to_clipboard(&canonical.to_string_lossy()) => {
                        return ExitCode::SUCCESS;
                    }
                    _ => {
                        eprintln!("Error: invalid repository path or clipboard copy failed");
                        return ExitCode::FAILURE;
                    }
                }
            }
            _ => {}
        }
    }

    let res = scan();

    if args.iter().any(|a| a == "--status") {
        let (text, class) = if res.dirty_repos > 0 {
            (format!("GIT: {} DIRTY", res.dirty_repos), "alert")
        } else {
            (format!("GIT: CLEAN ({} REPOS)", res.total_repos), "normal")
        };
        let tooltip = format!(
            "Git Radar - Developer Pulse\nTotal Repos: {}\nDirty Repos: {}\nModified Files: {}",
            res.total_repos, res.dirty_repos, res.total_modified
        );
        let out = StatusOutput {
            text,
            tooltip,
            class: class.to_string(),
        };
        match serde_json::to_string(&out) {
            Ok(json) => {
                println!("{}", json);
                return ExitCode::SUCCESS;
            }
            Err(err) => {
                eprintln!("Error: failed to serialize status JSON: {}", err);
                return ExitCode::FAILURE;
            }
        }
    }

    if args.iter().any(|a| a == "--json") {
        match serde_json::to_string_pretty(&res) {
            Ok(json) => {
                println!("{}", json);
                return ExitCode::SUCCESS;
            }
            Err(err) => {
                eprintln!("Error: failed to serialize scan JSON: {}", err);
                return ExitCode::FAILURE;
            }
        }
    }

    // Default and --scan output
    println!("GIT RADAR - REPOSITORY PULSE");
    println!(
        "Total Repos: {} | Dirty: {} | Modified Files: {}",
        res.total_repos, res.dirty_repos, res.total_modified
    );
    println!(
        "{:<25} {:<12} {:<10} {:<30}",
        "REPO", "BRANCH", "STATUS", "LAST COMMIT"
    );
    println!("{}", "-".repeat(80));
    for r in &res.repos {
        let status = if r.dirty {
            format!("{} files", r.modified_count)
        } else {
            "Clean".to_string()
        };
        println!(
            "{:<25} {:<12} {:<10} {:<30}",
            r.name, r.branch, status, r.last_commit
        );
    }

    ExitCode::SUCCESS
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicUsize, Ordering};

    static TEST_COUNTER: AtomicUsize = AtomicUsize::new(0);

    fn make_temp_dir(label: &str) -> PathBuf {
        let seq = TEST_COUNTER.fetch_add(1, Ordering::Relaxed);
        let dir = env::temp_dir().join(format!(
            "gitradar_test_{}_{}_{}",
            label,
            std::process::id(),
            seq
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    fn init_repo(dir: &Path) {
        let status = Command::new("git")
            .args(["init", "-q"])
            .current_dir(dir)
            .env("PATH", "/usr/bin:/bin")
            .output()
            .unwrap();
        assert!(status.status.success());
    }

    #[test]
    fn test_git_child_closes_stdout_and_sleeps_enforces_deadline() {
        let temp_dir = make_temp_dir("sleepy");
        init_repo(&temp_dir);

        let config_status = Command::new("git")
            .args([
                "config",
                "alias.sleepy",
                "!sh -c 'exec 1>&-; exec 2>&-; sleep 5'",
            ])
            .current_dir(&temp_dir)
            .env("PATH", "/usr/bin:/bin")
            .output()
            .unwrap();
        assert!(config_status.status.success());

        let start = Instant::now();
        let deadline = start + Duration::from_millis(150);
        let result = run_git_bounded(&temp_dir, &["sleepy"], deadline, 1024);
        let elapsed = start.elapsed();

        let _ = fs::remove_dir_all(&temp_dir);

        assert!(result.is_none(), "Expected command to fail on timeout");
        assert!(
            elapsed < Duration::from_millis(600),
            "Elapsed time {:?} exceeded deadline bound (must not block for 5s)",
            elapsed
        );
        assert!(
            elapsed >= Duration::from_millis(140),
            "Elapsed time {:?} returned too early",
            elapsed
        );
    }

    #[test]
    fn test_git_child_spawns_term_ignoring_background_descendant_retains_stdout() {
        let temp_dir = make_temp_dir("termleak");
        init_repo(&temp_dir);

        let pid_file = temp_dir.join("child.pid");
        let alias_cmd = format!(
            "!sh -c 'trap \"\" TERM; sleep 30 & echo $! > \"{}\"; exit 0'",
            pid_file.to_string_lossy()
        );
        let config_status = Command::new("git")
            .args(["config", "alias.termleak", &alias_cmd])
            .current_dir(&temp_dir)
            .env("PATH", "/usr/bin:/bin")
            .output()
            .unwrap();
        assert!(config_status.status.success());

        let start = Instant::now();
        let deadline = start + Duration::from_millis(150);
        let result = run_git_bounded(&temp_dir, &["termleak"], deadline, 1024);
        let elapsed = start.elapsed();

        assert!(result.is_none(), "Expected command to fail on timeout");
        assert!(
            elapsed < Duration::from_millis(600),
            "Elapsed time {:?} exceeded deadline bound (must not block for 30s)",
            elapsed
        );
        assert!(
            elapsed >= Duration::from_millis(140),
            "Elapsed time {:?} returned too early",
            elapsed
        );

        assert!(
            pid_file.exists(),
            "PID file should have been written by background child"
        );
        let pid_str = fs::read_to_string(&pid_file).unwrap();
        let bg_pid: i32 = pid_str.trim().parse().expect("Valid PID");
        assert!(bg_pid > 1, "Expected valid background PID");

        std::thread::sleep(Duration::from_millis(30));

        let is_alive = unsafe { kill(bg_pid, 0) == 0 };
        let _ = fs::remove_dir_all(&temp_dir);

        assert!(
            !is_alive,
            "Background descendant process {} should have been terminated and disappeared",
            bg_pid
        );
    }

    #[test]
    fn test_core_fsmonitor_hook_is_defused() {
        let temp_dir = make_temp_dir("fsmonitor");
        let canary_file = temp_dir.join("fsmonitor_executed.txt");
        let hook_script = temp_dir.join("bad_fsmonitor.sh");
        fs::write(
            &hook_script,
            format!("#!/bin/sh\necho pwned > '{}'\nexit 0\n", canary_file.display()),
        )
        .unwrap();

        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mut perms = fs::metadata(&hook_script).unwrap().permissions();
            perms.set_mode(0o755);
            fs::set_permissions(&hook_script, perms).unwrap();
        }

        init_repo(&temp_dir);

        let cfg_status = Command::new("git")
            .args(["config", "core.fsmonitor", &hook_script.to_string_lossy()])
            .current_dir(&temp_dir)
            .env("PATH", "/usr/bin:/bin")
            .output()
            .unwrap();
        assert!(cfg_status.status.success());

        let deadline = Instant::now() + Duration::from_millis(500);
        let res = run_git_bounded(&temp_dir, &["status", "--porcelain=v1", "-z", "--"], deadline, 4096);
        assert!(res.is_some());
        assert!(
            !canary_file.exists(),
            "Malicious core.fsmonitor hook should not be executed!"
        );

        let _ = fs::remove_dir_all(&temp_dir);
    }

    #[test]
    fn test_validate_repo_path_accepts_normal_repo() {
        let temp_dir = make_temp_dir("valid");
        init_repo(&temp_dir);
        assert!(validate_repo_path(&temp_dir));
        assert!(validate_action_path(&temp_dir.to_string_lossy()).is_some());
        let _ = fs::remove_dir_all(&temp_dir);
    }

    #[test]
    fn test_validate_repo_path_rejects_bad_names_control_chars_and_non_repos() {
        assert!(!validate_repo_path(Path::new("-repo")));
        assert!(!validate_repo_path(Path::new("")));
        assert!(!validate_repo_path(Path::new("/tmp/bad\nname")));
        assert!(!validate_repo_path(Path::new("/tmp/bad\0name")));
        assert!(validate_action_path("--upload-pack=evil").is_none());
        assert!(validate_action_path("/tmp/foo\rbar").is_none());
        assert!(validate_action_path("/tmp/foo\u{202E}bar").is_none());

        let base = make_temp_dir("badnames");
        let dash_repo = base.join("-evil");
        fs::create_dir_all(&dash_repo).unwrap();
        init_repo(&dash_repo);
        assert!(!validate_repo_path(&dash_repo));

        let non_repo = base.join("plaindir");
        fs::create_dir_all(&non_repo).unwrap();
        assert!(!validate_repo_path(&non_repo));
        assert!(validate_action_path(&non_repo.to_string_lossy()).is_none());

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn test_validate_repo_path_rejects_symlinked_and_external_git() {
        let base = make_temp_dir("gitlinks");
        let real_repo = base.join("real");
        fs::create_dir_all(&real_repo).unwrap();
        init_repo(&real_repo);

        #[cfg(unix)]
        {
            let symlink_repo = base.join("symrepo");
            fs::create_dir_all(&symlink_repo).unwrap();
            std::os::unix::fs::symlink(real_repo.join(".git"), symlink_repo.join(".git")).unwrap();
            assert!(!validate_repo_path(&symlink_repo));
        }

        let ext_gitfile_repo = base.join("extfile");
        fs::create_dir_all(&ext_gitfile_repo).unwrap();
        fs::write(
            ext_gitfile_repo.join(".git"),
            format!("gitdir: {}\n", real_repo.join(".git").display()),
        )
        .unwrap();
        assert!(!validate_repo_path(&ext_gitfile_repo));

        let internal_gitfile_repo = base.join("intfile");
        fs::create_dir_all(internal_gitfile_repo.join(".realgit")).unwrap();
        fs::write(internal_gitfile_repo.join(".git"), "gitdir: ./.realgit\n").unwrap();
        assert!(validate_repo_path(&internal_gitfile_repo));

        let _ = fs::remove_dir_all(&base);
    }

    #[test]
    fn test_sanitize_strips_ansi_osc_control_and_bidi() {
        let dirty = "\x1b[31mred\x1b[0m \x1b]52;c;abc\x07ok\n\t\r\u{202E}evil\u{FEFF}!";
        assert_eq!(sanitize(dirty, 80), "red okevil!");
        assert_eq!(sanitize("abcdef", 3), "abc");
    }

    #[test]
    fn test_parse_status_porcelain_z_codes_renames_unicode_and_cap() {
        let input = concat!(
            "?? new file.txt\0",
            "A  staged.rs\0",
            " M modified.rs\0",
            "M  both.rs\0",
            " D deleted.rs\0",
            "R  newname.rs\0oldname.rs\0",
            "UU conflict.rs\0",
            " M café.rs\0",
        );
        let (total, untracked, staged, files) = parse_status_porcelain_z(input);
        assert_eq!(total, 8);
        assert_eq!(untracked, 1);
        assert_eq!(staged, 3);
        assert_eq!(files.len(), 8);
        assert_eq!(files[0], "[NEW] new file.txt");
        assert_eq!(files[1], "[ADD] staged.rs");
        assert_eq!(files[2], "[MOD] modified.rs");
        assert_eq!(files[3], "[STG] both.rs");
        assert_eq!(files[4], "[DEL] deleted.rs");
        assert_eq!(files[5], "[REN] newname.rs");
        assert_eq!(files[6], "[CNF] conflict.rs");
        assert_eq!(files[7], "[MOD] café.rs");

        // Cap check (13 files -> 12 entries + singular summary)
        let mut big = String::new();
        for i in 0..13 {
            big.push_str(&format!("?? f{}.txt\0", i));
        }
        let (total13, untracked13, _, files13) = parse_status_porcelain_z(&big);
        assert_eq!(total13, 13);
        assert_eq!(untracked13, 13);
        assert_eq!(files13.len(), 13);
        assert_eq!(files13[12], "... and 1 more file");
    }

    #[test]
    fn test_parse_rev_list_and_log_with_pipes() {
        assert_eq!(parse_rev_list_counts("3\t5\n"), (5, 3));
        assert_eq!(parse_rev_list_counts("invalid"), (0, 0));

        let log = "abc1234\0feat: support a | b \"quoted\"\0Ozan\x1b[31m\x002 hours ago\n";
        let (commit, author, time) = parse_log_output(log);
        assert_eq!(commit, "abc1234 feat: support a | b \"quoted\"");
        assert_eq!(author, "Ozan");
        assert_eq!(time, "2 hours ago");

        let (empty_commit, _, _) = parse_log_output("");
        assert_eq!(empty_commit, "No commits yet");
    }

    #[test]
    fn test_inspect_repo_and_json_serialization_roundtrip() {
        let temp_dir = make_temp_dir("roundtrip");
        init_repo(&temp_dir);

        fs::write(temp_dir.join("tracked.txt"), "v1\n").unwrap();
        let run_git = |args: &[&str]| {
            let st = Command::new("git")
                .args(args)
                .current_dir(&temp_dir)
                .env("PATH", "/usr/bin:/bin")
                .env("GIT_AUTHOR_NAME", "Tester")
                .env("GIT_AUTHOR_EMAIL", "tester@example.com")
                .env("GIT_COMMITTER_NAME", "Tester")
                .env("GIT_COMMITTER_EMAIL", "tester@example.com")
                .output()
                .unwrap();
            assert!(st.status.success(), "git {:?} failed", args);
        };
        run_git(&["checkout", "-b", "main"]);
        run_git(&["add", "tracked.txt"]);
        run_git(&["commit", "-m", "init: pipe | \"quote\" \\ slash"]);

        fs::write(temp_dir.join("tracked.txt"), "v2\n").unwrap();
        fs::write(temp_dir.join("untracked.txt"), "hello\n").unwrap();

        let deadline = Instant::now() + Duration::from_millis(1500);
        let info = inspect_repo(&temp_dir, deadline);
        assert!(info.dirty);
        assert_eq!(info.branch, "main");
        assert_eq!(info.modified_count, 2);
        assert_eq!(info.untracked_count, 1);
        assert!(info.last_commit.contains("pipe | \"quote\" \\ slash"));

        let json = serde_json::to_string(&info).unwrap();
        let decoded: RepoInfo = serde_json::from_str(&json).unwrap();
        assert_eq!(decoded, info);

        let _ = fs::remove_dir_all(&temp_dir);
    }
}
