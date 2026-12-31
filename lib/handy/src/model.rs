// Adapted from Handy v0.9.3 src-tauri/src/managers/model.rs (MIT).
// Keep filesystem and inference semantics independent of the Tauri shell.
use anyhow::{ensure, Context, Result};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

#[derive(Deserialize)]
pub struct Catalog {
    identifier: String,
    pub models: Vec<ModelInfo>,
}

#[derive(Deserialize, Serialize)]
pub struct ModelInfo {
    pub id: String,
    name: String,
    description: String,
    filename: String,
    url: String,
    sha256: String,
    size_mb: u64,
    recommended: bool,
    #[serde(default)]
    installed: bool,
    #[serde(default)]
    managed: bool,
    #[serde(skip)]
    path: Option<PathBuf>,
}

pub struct ModelManager {
    pub available: Vec<ModelInfo>,
    models_dir: PathBuf,
    preferred: Option<String>,
}
impl ModelManager {
    pub fn new() -> Result<Self> {
        let data = dirs::data_dir().context("No user data directory")?;
        let catalog: Catalog = serde_json::from_str(include_str!("../catalog.json"))?;
        let handy = data.join(&catalog.identifier);
        let managed = data.join("switcharoo").join("models");
        Ok(Self::discover(
            catalog,
            managed,
            handy,
            std::env::var_os("HANDY_MODELS_DIR").map(PathBuf::from),
        ))
    }

    fn discover(
        catalog: Catalog,
        models_dir: PathBuf,
        handy: PathBuf,
        extra: Option<PathBuf>,
    ) -> Self {
        #[derive(Deserialize)]
        struct Settings {
            selected_model: String,
        }
        #[derive(Deserialize)]
        struct Store {
            settings: Settings,
        }
        let preferred = File::open(handy.join("settings_store.json"))
            .ok()
            .and_then(|f| serde_json::from_reader::<_, Store>(f.take(4_000_000)).ok())
            .map(|store| store.settings.selected_model);
        let mut available = catalog.models;
        let roots = [extra, Some(models_dir.clone()), Some(handy.join("models"))];
        for item in &mut available {
            item.path = roots
                .iter()
                .flatten()
                .map(|p| p.join(&item.filename))
                .find(|p| Self::complete(p));
            item.installed = item.path.is_some();
            item.managed = item.path.as_ref() == Some(&models_dir.join(&item.filename));
        }
        Self {
            available,
            models_dir,
            preferred,
        }
    }

    const FILES: [&'static str; 4] = [
        "encoder-model.int8.onnx",
        "decoder_joint-model.int8.onnx",
        "nemo128.onnx",
        "vocab.txt",
    ];
    fn complete(dir: &Path) -> bool {
        Self::FILES.iter().all(|name| {
            dir.join(name)
                .metadata()
                .is_ok_and(|m| m.is_file() && m.len() > 0)
        })
    }

    pub fn selected(&self, id: &str) -> Option<&ModelInfo> {
        if id != "auto" {
            return self.available.iter().find(|m| m.id == id);
        }
        self.available.iter().max_by_key(|m| {
            (
                m.installed,
                self.preferred.as_ref() == Some(&m.id),
                m.recommended,
            )
        })
    }

    pub fn path(&self, id: &str) -> Result<&Path> {
        self.selected(id)
            .and_then(|m| m.path.as_deref())
            .context("Download a speech model first")
    }

    fn compute_sha256(path: &Path) -> Result<String> {
        let mut file = File::open(path)?;
        let mut hasher = Sha256::new();
        let mut buffer = [0u8; 65536];
        loop {
            let n = file.read(&mut buffer)?;
            if n == 0 {
                break;
            }
            hasher.update(&buffer[..n]);
        }
        Ok(format!("{:x}", hasher.finalize()))
    }

    fn install(partial: &Path, model_path: &Path, expected: &str) -> Result<()> {
        if Self::compute_sha256(partial)? != expected {
            fs::remove_file(partial)?;
            anyhow::bail!("Model checksum mismatch. Retry the download.");
        }
        let stage = tempfile::Builder::new()
            .prefix(".extracting-")
            .tempdir_in(model_path.parent().unwrap())?;
        let input = flate2::read::GzDecoder::new(File::open(partial)?);
        tar::Archive::new(input).unpack(stage.path())?;
        let dirs: Vec<_> = fs::read_dir(stage.path())?
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.is_dir())
            .collect();
        let source = if dirs.len() == 1 {
            dirs[0].as_path()
        } else {
            stage.path()
        };
        ensure!(Self::complete(source), "Missing speech model files");
        ensure!(!model_path.exists(), "Model folder is already occupied");
        fs::rename(source, model_path)?;
        fs::remove_file(partial)?;
        Ok(())
    }

    // Copy only inference files. No settings, recordings or history.
    pub fn keep_model(&self, id: &str) -> Result<()> {
        let model = self.selected(id).context("Unknown speech model")?;
        let source = self.path(id)?;
        let target = self.models_dir.join(&model.filename);
        if Self::complete(&target) {
            return Ok(());
        }
        fs::create_dir_all(&self.models_dir)?;
        let lock = File::create(self.models_dir.join(".download.lock"))?;
        fs2::FileExt::try_lock_exclusive(&lock).context("Another model operation is active")?;
        ensure!(!target.exists(), "Model folder is already occupied");
        let stage = tempfile::Builder::new()
            .prefix(".copying-")
            .tempdir_in(&self.models_dir)?;
        let copy = stage.path().join("model");
        fs::create_dir(&copy)?;
        for name in Self::FILES {
            let from = source.join(name);
            let to = copy.join(name);
            fs::copy(&from, &to)?;
            ensure!(
                Self::compute_sha256(&from)? == Self::compute_sha256(&to)?,
                "Incomplete model copy"
            );
        }
        ensure!(Self::complete(&copy), "Missing speech model files");
        fs::rename(copy, target)?;
        Ok(())
    }

    pub fn download_model(&self, id: &str) -> Result<()> {
        let model = self.selected(id).context("Unknown speech model")?;
        if model.installed {
            return Ok(());
        }
        fs::create_dir_all(&self.models_dir)?;
        let target = self.models_dir.join(&model.filename);
        let partial = self.models_dir.join(format!("{}.partial", model.filename));
        let lock = File::create(self.models_dir.join(".download.lock"))?;
        fs2::FileExt::try_lock_exclusive(&lock).context("Another download is active")?;
        let mut offset = partial.metadata().map(|m| m.len()).unwrap_or_default();
        let agent: ureq::Agent = ureq::Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(1800)))
            .timeout_recv_body(Some(Duration::from_secs(45)))
            .http_status_as_error(false)
            .build()
            .into();
        let mut request = agent.get(&model.url);
        if offset > 0 {
            request = request.header("Range", format!("bytes={offset}-"));
        }
        let mut response = request.call()?;
        match response.status().as_u16() {
            200 => offset = 0,
            206 => ensure!(
                response
                    .headers()
                    .get("Content-Range")
                    .and_then(|v| v.to_str().ok())
                    .is_some_and(|v| v.starts_with(&format!("bytes {offset}-"))),
                "Bad resume offset"
            ),
            416 if offset > 0 => return Self::install(&partial, &target, &model.sha256),
            code => anyhow::bail!("Download failed (HTTP {code})"),
        }
        let mut file = OpenOptions::new()
            .create(true)
            .write(true)
            .truncate(offset == 0)
            .append(offset > 0)
            .open(&partial)?;
        let mut input = response.body_mut().as_reader();
        let mut buf = [0; 65536];
        let mut last = 0;
        loop {
            let n = input.read(&mut buf)?;
            if n == 0 {
                break;
            }
            offset += n as u64;
            ensure!(offset <= 1_000_000_000, "Unexpected archive size");
            file.write_all(&buf[..n])?;
            if offset - last > 2_000_000 {
                println!("{}", offset / 1_000_000);
                last = offset;
            }
        }
        file.sync_all()?;
        drop(file);
        Self::install(&partial, &target, &model.sha256)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn empty(dir: &Path) -> ModelManager {
        ModelManager::discover(
            serde_json::from_str(include_str!("../catalog.json")).unwrap(),
            dir.join("new"),
            dir.join("existing"),
            None,
        )
    }
    #[test]
    fn reuse_and_preference() -> Result<()> {
        let root = tempfile::tempdir()?;
        let manager = empty(root.path());
        let old = root.path().join("existing");
        let selected = &manager.available[0];
        for m in &manager.available {
            let dir = old.join("models").join(&m.filename);
            fs::create_dir_all(&dir)?;
            for name in [
                "encoder-model.int8.onnx",
                "decoder_joint-model.int8.onnx",
                "nemo128.onnx",
                "vocab.txt",
            ] {
                fs::write(dir.join(name), b"x")?;
            }
        }
        fs::write(
            old.join("settings_store.json"),
            serde_json::to_vec(&serde_json::json!({"settings":{"selected_model":selected.id}}))?,
        )?;
        let manager = empty(root.path());
        assert_eq!(manager.selected("auto").unwrap().id, selected.id);
        manager.download_model("auto")?;
        assert!(!manager.models_dir.exists());
        assert!(manager.path("auto")?.starts_with(&old));
        manager.keep_model("auto")?;
        assert!(ModelManager::complete(manager.path("auto")?));
        let after = empty(root.path());
        assert!(after.selected("auto").unwrap().managed);
        fs::rename(&old, root.path().join("disconnected"))?;
        assert!(empty(root.path())
            .path(&selected.id)?
            .starts_with(&manager.models_dir));
        Ok(())
    }
    #[test]
    fn reject_corruption() -> Result<()> {
        let root = tempfile::tempdir()?;
        let partial = root.path().join("x.partial");
        let target = root.path().join("x");
        fs::write(&partial, b"bad archive")?;
        assert!(ModelManager::install(&partial, &target, "bad").is_err());
        assert!(!partial.exists() && !target.exists());
        Ok(())
    }
    #[test]
    #[ignore = "downloads a real Handy model in a temporary directory"]
    fn fresh_install() -> Result<()> {
        let root = tempfile::tempdir()?;
        let first = empty(root.path());
        let id = &first.available[0].id;
        first.download_model(id)?;
        assert!(empty(root.path()).path(id)?.is_dir());
        Ok(())
    }
}
