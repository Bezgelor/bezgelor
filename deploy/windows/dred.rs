//! Built as an example against the pinned DRED core, never linked into the helper.
use base64::{engine::general_purpose::STANDARD, Engine};
use dred_core::local::{self, Action, Runtime, Stage, Status};
use ed25519_dalek::{Signer, SigningKey};
use sha2::{Digest, Sha256};
use std::{
    env, fs,
    io::{BufRead, BufReader, Write},
    net::{TcpListener, TcpStream},
    path::Path,
    thread,
    time::{Duration, Instant},
};

async fn install(root: &Path, binary: &str) {
    let upgrade = matches!(binary, "new-fixture.exe" | "new.bin");
    let target = format!("{}-{}", env::consts::OS, env::consts::ARCH);
    let prefix = format!("/{target}/");
    let version = match binary {
        "bezgelor-local.exe" => "1.2.12",
        _ if upgrade => "0.1.1",
        _ => "0.1.0",
    };
    let bytes = fs::read(binary).unwrap();
    let digest = hex::encode(Sha256::digest(&bytes));
    let key = SigningKey::from_bytes(&[41; 32]); // Debug-only loopback feed.
    let manifest = serde_json::to_vec(&serde_json::json!({
        "protocol":1, "version":version, "target":target,
        "min_dred":"0.2.0", "client_build":16042, "helper_size":bytes.len(), "helper_sha256":digest
    }))
    .unwrap();
    let sig = key.sign(&manifest).to_bytes();
    let feed = TcpListener::bind("127.0.0.1:0").unwrap();
    env::set_var(
        "DRED_DEV_RUNTIME_PUBLIC_KEY",
        STANDARD.encode(key.verifying_key().as_bytes()),
    );
    env::set_var(
        "DRED_DEV_RUNTIME_FEED",
        format!("http://{}", feed.local_addr().unwrap()),
    );
    let serve = thread::spawn(move || {
        for stream in feed.incoming().take(5) {
            let mut stream = stream.unwrap();
            let mut input = BufReader::new(&stream).lines().map(Result::unwrap);
            let req = input.next().unwrap();
            for line in input {
                if line.is_empty() {
                    break;
                }
            }
            let path = req
                .split_whitespace()
                .nth(1)
                .unwrap()
                .strip_prefix(&prefix)
                .unwrap();
            let body: &[u8] = match path {
                "manifest.json" => &manifest,
                "manifest.sig" => &sig,
                _ => {
                    assert_eq!(path, digest);
                    &bytes
                }
            };
            write!(
                stream,
                "HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: {}\r\n\r\n",
                body.len()
            )
            .unwrap();
            stream.write_all(body).unwrap();
        }
    });
    if upgrade {
        let reviewed = local::check_upgrade(root).await.unwrap().unwrap();
        local::upgrade(root, reviewed).await.unwrap();
    } else {
        let offer = local::offer().await.unwrap();
        local::install(root, offer).await.unwrap();
    }
    serve.join().unwrap();
    println!("Verified manifest and installed signed {target} helper through DRED");
}

fn run(rt: &mut Runtime, root: &Path, action: Action) -> Status {
    #[cfg(windows)]
    let client = root;
    #[cfg(target_os = "linux")]
    let folder_name = env::var_os("WILDSTAR_CLIENT_DIR").expect("Set WILDSTAR_CLIENT_DIR");
    #[cfg(target_os = "linux")]
    let client = Path::new(&folder_name);
    let test = action.developer();
    let folder = matches!(action, Action::Setup | Action::CreateTest).then_some(client);
    let mut state = rt.request(root, action, folder).unwrap();
    let start = Instant::now();
    println!("{:?} {}", state.stage, state.message);
    while matches!(state.stage, Stage::Busy | Stage::Starting | Stage::Stopping) {
        assert!(start.elapsed().as_secs() < if cfg!(windows) { 220 } else { 900 });
        thread::sleep(Duration::from_millis(500));
        let next = rt
            .request(
                root,
                if test {
                    Action::TestStatus
                } else {
                    Action::Status
                },
                None,
            )
            .unwrap();
        if next.message != state.message {
            println!("{:?} {}", next.stage, next.message);
        }
        state = next;
    }
    state
}

#[cfg(windows)]
#[tokio::main(flavor = "current_thread")]
async fn main() {
    use std::process::Command;
    // Exercise the real package before substituting the CI-only client.
    let clean = env::current_dir().unwrap().join("clean");
    install(&clean, "bezgelor-local.exe").await;
    let mut probe = Runtime::default();
    run(&mut probe, &clean, Action::Status);
    probe.request(&clean, Action::Setup, Some(&clean)).unwrap();
    let deadline = Instant::now() + Duration::from_secs(90);
    loop {
        assert!(Instant::now() < deadline);
        thread::sleep(Duration::from_millis(500));
        match probe.request(&clean, Action::Status, None) {
            Ok(status) => assert!(matches!(status.stage, Stage::Busy)),
            Err(err) => {
                assert!(err.to_string().contains("16042"), "{err}");
                break;
            }
        }
    }
    assert!(!clean.join("personal").exists());
    assert!(matches!(
        run(&mut probe, &clean, Action::Status).stage,
        Stage::Missing
    ));
    probe.disconnect().unwrap();
    println!("Clean package refused a missing game client without creating a world");

    let root = env::current_dir().unwrap().join("local-server");
    let mut rt = Runtime::default();
    install(&root, "fixture.exe").await;
    assert!(matches!(
        run(&mut rt, &root, Action::Status).stage,
        Stage::Missing
    ));
    let mut other = Runtime::default();
    let err = other.request(&root, Action::Status, None).unwrap_err();
    assert!(err.to_string().contains("Another Local Server"));
    drop(other);
    assert!(run(&mut rt, &root, Action::Setup)
        .capabilities
        .contains(&"create_account".into()));
    assert!(run(&mut rt, &root, Action::CreateAccount)
        .capabilities
        .contains(&"start".into()));
    // Separate databases, distinct credentials and independent recovery points.
    let backup = run(&mut rt, &root, Action::Backup).points[0].id;
    run(&mut rt, &root, Action::Restore { id: backup });
    assert!(!root.join("disposable").exists());
    run(&mut rt, &root, Action::TestStatus);
    assert!(!root.join("disposable").exists());
    run(&mut rt, &root, Action::CreateTest);
    run(&mut rt, &root, Action::TestAccount);
    assert!(
        fs::read(root.join("personal/keys.json")).unwrap()
            != fs::read(root.join("disposable/keys.json")).unwrap()
    );
    let snap = run(&mut rt, &root, Action::Snapshot).points[0].id;
    run(&mut rt, &root, Action::Reset { id: snap });
    assert!(matches!(
        run(&mut rt, &root, Action::StartTest).stage,
        Stage::Running
    ));
    assert!(run(&mut rt, &root, Action::Status).capabilities.is_empty());
    run(&mut rt, &root, Action::Smoke);
    run(&mut rt, &root, Action::Report);
    assert_eq!(rt.report().unwrap().matches("Pass").count(), 4);
    assert!(Command::new("python/python.exe")
        .args(["-I", "login.py"])
        .status()
        .unwrap()
        .success());
    run(&mut rt, &root, Action::EndTest);
    run(&mut rt, &root, Action::Status);
    println!("PASS personal backup and restore, disposable setup, reset, smoke, report, login and shutdown");
    for boot in 1..=3 {
        if boot == 3 {
            install(&root, "new-fixture.exe").await;
            let state = run(&mut rt, &root, Action::Status);
            assert_eq!(state.version, "0.1.1");
            assert!(root.join("personal/db/PG_VERSION").is_file());
            let active = fs::read_to_string(root.join("current")).unwrap();
            assert!(root
                .join(active.trim())
                .join("disposable/account")
                .is_file());
            println!("Selected updated helper and retained both worlds");
        }
        assert!(matches!(
            run(&mut rt, &root, Action::Start).stage,
            Stage::Running
        ));
        assert!(Command::new("python/python.exe")
            .args(["-I", "login.py"])
            .status()
            .unwrap()
            .success());
        if boot == 1 {
            assert!(matches!(
                run(&mut rt, &root, Action::Stop).stage,
                Stage::Stopped
            ));
        } else {
            rt.shutdown(&root).unwrap();
        }
        for port in [6600, 23115, 24000, 4000, 4002, 55436] {
            assert!(TcpStream::connect(("127.0.0.1", port)).is_err());
        }
    }
    println!("PASS signed DRED install, setup, local administrator, login, save, restart, upgrade and quit");
}

// Interactive Linux proof. Both packages contain the real worker and no fixture.
// Run in an empty disposable directory with a private copy of the client.
#[cfg(target_os = "linux")]
#[tokio::main(flavor = "current_thread")]
async fn main() {
    let root = env::current_dir().unwrap().join("local-server");
    assert!(!root.exists(), "Use a fresh directory");
    let mut rt = Runtime::default();
    install(&root, "base.bin").await;
    run(&mut rt, &root, Action::Status);
    run(&mut rt, &root, Action::Setup);
    run(&mut rt, &root, Action::CreateAccount);
    assert!(matches!(
        run(&mut rt, &root, Action::Start).stage,
        Stage::Running
    ));
    rt.shutdown(&root).unwrap();
    install(&root, "new.bin").await;
    assert_eq!(run(&mut rt, &root, Action::Status).version, "0.1.1");
    assert!(root.join("personal/db/PG_VERSION").is_file());
    assert!(matches!(
        run(&mut rt, &root, Action::Start).stage,
        Stage::Running
    ));
    run(&mut rt, &root, Action::Play);
    println!("Verify login in WildStar, then create a file named quit in this directory.");
    for _ in 0..1800 {
        if Path::new("quit").exists() {
            break;
        }
        thread::sleep(Duration::from_secs(1));
    }
    rt.shutdown(&root).unwrap();
    for port in [6600, 23115, 24000, 4000, 4002, 55436] {
        assert!(TcpStream::connect(("127.0.0.1", port)).is_err());
    }
    println!("PASS signed Linux install, account, startup, upgrade and quit");
}
