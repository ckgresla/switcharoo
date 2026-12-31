// Parakeet load and inference adapted from Handy v0.9.3,
// src-tauri/src/managers/transcription.rs. See LICENSE-Handy.
mod model;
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
        "--transcribe" => {}
        _ => {
            return Err(
                "Use --models, --keep, --fetch or --transcribe with an optional model ID".into(),
            )
        }
    }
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
        println!("{}", serde_json::to_string(text.trim())?);
    }
    Ok(())
}
