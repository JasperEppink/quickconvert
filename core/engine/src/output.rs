use crate::cancel;
use std::path::{Path, PathBuf};

/// Path for a new file next to `input` with extension `ext`, never clobbering
/// an existing file: `photo.jpg`, then `photo (1).jpg`, `photo (2).jpg`, …
/// With a suffix: `photo (small).jpg`, then `photo (small) (1).jpg`, …
pub fn next_to(input: &Path, ext: &str, suffix: Option<&str>) -> PathBuf {
    let dir = input.parent().unwrap_or(Path::new(""));
    let mut stem = input
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| "output".into());
    if let Some(suffix) = suffix.map(str::trim).filter(|s| !s.is_empty()) {
        stem = format!("{stem} ({suffix})");
    }

    let candidate = dir.join(format!("{stem}.{ext}"));
    if !candidate.exists() {
        return candidate;
    }
    (1..)
        .map(|n| dir.join(format!("{stem} ({n}).{ext}")))
        .find(|p| !p.exists())
        .expect("unbounded range always yields a free name")
}

/// A free path for `name` in `dir`: `Foto's`, then `Foto's (1)`, … For a file the
/// counter goes before the extension (`notes (1).txt`); a folder keeps its whole name.
pub fn free_name(dir: &Path, name: &str, is_dir: bool) -> PathBuf {
    let taken = |p: &Path| p.symlink_metadata().is_ok();
    let candidate = dir.join(name);
    if !taken(&candidate) {
        return candidate;
    }
    let (stem, ext) = match name.rsplit_once('.') {
        Some((stem, ext)) if !is_dir && !stem.is_empty() => (stem, format!(".{ext}")),
        _ => (name, String::new()),
    };
    (1..)
        .map(|n| dir.join(format!("{stem} ({n}){ext}")))
        .find(|p| !taken(p))
        .expect("unbounded range always yields a free name")
}

/// A result being written. Work goes to a hidden file next to the final one
/// (`.qc-partial-photo.jpg`), which only gets its real name on [`Staged::commit`].
/// So a crash, error or cancel never leaves a half-written file under a real name,
/// and the temporary file is removed again when the job fails or is cancelled.
pub struct Staged {
    final_path: PathBuf,
    temp: PathBuf,
    committed: bool,
}

impl Staged {
    pub fn new(final_path: PathBuf) -> Staged {
        let dir = final_path.parent().unwrap_or(Path::new(""));
        let name = final_path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .unwrap_or_else(|| "output".into());
        let temp = dir.join(format!(".qc-partial-{name}"));
        cancel::track_file(&temp);
        Staged {
            final_path,
            temp,
            committed: false,
        }
    }

    /// Where to write; keeps the final extension, so tools that look at it still work.
    pub fn path(&self) -> &Path {
        &self.temp
    }

    /// Gives the finished file its real name.
    pub fn commit(mut self) -> std::io::Result<PathBuf> {
        std::fs::rename(&self.temp, &self.final_path)?;
        cancel::untrack_file(&self.temp);
        self.committed = true;
        Ok(self.final_path.clone())
    }
}

impl Drop for Staged {
    fn drop(&mut self) {
        if !self.committed {
            let _ = std::fs::remove_file(&self.temp);
            cancel::untrack_file(&self.temp);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_counter_when_taken() {
        let dir = tempfile::tempdir().unwrap();
        let input = dir.path().join("photo.png");
        assert_eq!(next_to(&input, "jpg", None), dir.path().join("photo.jpg"));

        std::fs::write(dir.path().join("photo.jpg"), b"").unwrap();
        assert_eq!(
            next_to(&input, "jpg", None),
            dir.path().join("photo (1).jpg")
        );
    }

    #[test]
    fn suffix_goes_before_counter() {
        let dir = tempfile::tempdir().unwrap();
        let input = dir.path().join("photo.jpg");
        let first = next_to(&input, "jpg", Some("small"));
        assert_eq!(first, dir.path().join("photo (small).jpg"));

        std::fs::write(&first, b"").unwrap();
        assert_eq!(
            next_to(&input, "jpg", Some("small")),
            dir.path().join("photo (small) (1).jpg")
        );
    }

    #[test]
    fn staged_file_appears_only_on_commit() {
        let dir = tempfile::tempdir().unwrap();
        let target = dir.path().join("out.txt");
        let staged = Staged::new(target.clone());
        std::fs::write(staged.path(), b"hi").unwrap();
        assert!(!target.exists());
        assert_eq!(staged.commit().unwrap(), target);
        assert!(target.exists());

        let dropped = Staged::new(dir.path().join("never.txt"));
        std::fs::write(dropped.path(), b"half").unwrap();
        drop(dropped);
        assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1);
    }
}
