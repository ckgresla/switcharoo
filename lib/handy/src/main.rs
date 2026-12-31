// Parakeet load and inference adapted from Handy v0.9.3,
// src-tauri/src/managers/transcription.rs. See LICENSE-Handy.
mod model;
mod text;

#[derive(serde::Deserialize)]
struct Vocabulary {
    language: String,
    words: Vec<String>,
    fillers: Option<Vec<String>>,
    clean: bool,
}

impl Vocabulary {
    fn read() -> anyhow::Result<Self> {
        let mut size = [0; 4];
        std::io::stdin().read_exact(&mut size)?;
        let size = u32::from_le_bytes(size) as usize;
        anyhow::ensure!(size <= 256_000, "Vocabulary too large");
        let mut bytes = vec![0; size];
        std::io::stdin().read_exact(&mut bytes)?;
        let options: Self = serde_json::from_slice(&bytes)?;
        anyhow::ensure!(
            options.words.len() <= 500 && options.fillers.as_ref().is_none_or(|v| v.len() <= 100),
            "Too many vocabulary entries"
        );
        Ok(options)
    }

    fn apply(&self, raw: &str) -> String {
        let corrected = text::apply_custom_words(raw, &self.words, 0.18);
        if self.clean {
            text::filter_transcription_output(&corrected, &self.language, &self.fillers)
        } else {
            corrected
        }
    }
}
use std::io::{self, Read};
use transcribe_rs::onnx::{
    parakeet::{ParakeetModel, ParakeetParams, TimestampGranularity},
    Quantization,
};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let manager = model::ModelManager::new()?;
    let mut args = std::env::args().skip(1);
    let command = args.next().unwrap_or_default();
    let id = args.next().unwrap_or_else(|| "auto".into());
    match command.as_str() {
        "--models" => {
            println!(
                "{}",
                serde_json::json!({"models": manager.available, "selected": manager.selected(&id).map(|m| &m.id)})
            );
            return Ok(());
        }
        "--keep" => {
            manager.keep_model(&id)?;
            return Ok(());
        }
        "--fetch" => {
            manager.download_model(&id)?;
            return Ok(());
        }
        "--transcribe" | "--dictate" => {}
        _ => {
            return Err(
                "Use --models, --keep, --fetch or --transcribe with an optional model ID".into(),
            )
        }
    }
    let vocabulary = (command == "--dictate")
        .then(Vocabulary::read)
        .transpose()?;
    let path = manager.path(&id)?;
    let mut engine = ParakeetModel::load(std::path::Path::new(&path), &Quantization::Int8)?;
    let params = ParakeetParams {
        timestamp_granularity: Some(TimestampGranularity::Segment),
        ..Default::default()
    };

    // One length-prefixed 16 kHz mono PCM utterance per request. No audio files.
    let mut input = io::stdin().lock();
    let mut header = [0; 4];
    while input.read_exact(&mut header).is_ok() {
        let count = u32::from_le_bytes(header) as usize;
        if !(1600..=16000 * 180).contains(&count) {
            return Err("Invalid recording length".into());
        }
        let mut bytes = vec![0; count * 2];
        input.read_exact(&mut bytes)?;
        let audio: Vec<_> = bytes
            .chunks_exact(2)
            .map(|p| i16::from_le_bytes([p[0], p[1]]) as f32 / 32768.0)
            .collect();
        let text = engine.transcribe_with(&audio, &params)?.text;
        let result = match &vocabulary {
            Some(options) => options.apply(&text),
            None => text,
        };
        println!("{}", serde_json::to_string(result.trim())?);
    }
    Ok(())
}
