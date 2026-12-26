//! Prepare replacements beside their destination before publishing them.
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

static NEXT: AtomicU64 = AtomicU64::new(0);

fn sibling(path: &Path) -> PathBuf {
    path.with_file_name(format!(
        ".tua-stage-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ))
}

type WriteDigests = std::collections::BTreeMap<PathBuf, String>;
thread_local! {
    static WRITE_DIGESTS: std::cell::RefCell<Option<WriteDigests>> = const { std::cell::RefCell::new(None) };
}

pub(crate) fn with_write_digests<T>(run: impl FnOnce() -> T) -> (T, WriteDigests) {
    struct Restore(Option<WriteDigests>);
    impl Drop for Restore {
        fn drop(&mut self) {
            WRITE_DIGESTS.with(|writes| writes.replace(self.0.take()));
        }
    }
    let _restore = Restore(WRITE_DIGESTS.with(|writes| writes.replace(Some(Default::default()))));
    let result = run();
    (result, WRITE_DIGESTS.with(|writes| writes.take().unwrap()))
}

// Only content outputs can reuse a file. Signals such as .tuahotreload
// still need a fresh write even if their bytes happen to match.
pub(crate) fn write_if_changed(path: impl AsRef<Path>, bytes: impl AsRef<[u8]>) -> io::Result<()> {
    let path = path.as_ref();
    let bytes = bytes.as_ref();
    if let Some(file) = matching_file(path, bytes.len() as u64)? {
        if equal_contents(file, bytes)? {
            return Ok(());
        }
    }
    write(path, bytes)
}

fn matching_file(path: &Path, size: u64) -> io::Result<Option<File>> {
    let parent = path
        .parent()
        .ok_or_else(|| io::Error::other("missing parent"))?;
    tua_core::path_security::reject_symlink_path(parent, path).map_err(io::Error::other)?;
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.is_file() && meta.len() == size => Ok(File::open(path).ok()),
        _ => Ok(None),
    }
}

fn equal_contents(mut existing: File, mut desired: impl Read) -> io::Result<bool> {
    let mut a = [0u8; 16384];
    let mut b = [0u8; 16384];
    loop {
        let n = desired.read(&mut a)?;
        if n == 0 {
            return Ok(existing.read(&mut b)? == 0);
        }
        if existing.read_exact(&mut b[..n]).is_err() || a[..n] != b[..n] {
            return Ok(false);
        }
    }
}

pub(crate) fn write(path: impl AsRef<Path>, bytes: impl AsRef<[u8]>) -> io::Result<()> {
    let path = path.as_ref();
    let bytes = bytes.as_ref();
    write_with(path, |file| file.write_all(bytes))?;
    WRITE_DIGESTS.with(|writes| {
        if let Some(writes) = writes.borrow_mut().as_mut() {
            use sha2::{Digest, Sha256};
            writes.insert(path.to_owned(), format!("{:x}", Sha256::digest(bytes)));
        }
    });
    Ok(())
}

fn write_with(path: &Path, writer: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    write_with_options(path, writer, true)
}

pub(crate) fn copy(source: &Path, destination: &Path) -> io::Result<()> {
    use std::io::Seek;
    let mut source = File::open(source)?;
    let metadata = source.metadata()?;
    let permissions = metadata.permissions();
    if metadata.is_file() {
        if let Some(file) = matching_file(destination, metadata.len())? {
            if file.metadata()?.permissions() == permissions && equal_contents(file, &mut source)? {
                return Ok(());
            }
            source.rewind()?;
        }
    }
    write_with_options(
        destination,
        |file| {
            io::copy(&mut source, file)?;
            file.set_permissions(permissions)
        },
        false,
    )
}

fn write_with_options(
    path: &Path,
    writer: impl FnOnce(&mut File) -> io::Result<()>,
    preserve_permissions: bool,
) -> io::Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| io::Error::other("destination has no parent"))?;
    tua_core::path_security::reject_symlink_path(parent, path).map_err(io::Error::other)?;
    let (temp, mut file) = loop {
        let temp = sibling(path);
        match OpenOptions::new().write(true).create_new(true).open(&temp) {
            Ok(file) => break (temp, file),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error),
        }
    };
    let result = (|| {
        writer(&mut file)?;
        if preserve_permissions {
            if let Ok(metadata) = fs::metadata(path) {
                file.set_permissions(metadata.permissions())?;
            }
        }
        file.sync_all()?;
        drop(file);
        tua_core::path_security::reject_symlink_path(parent, path).map_err(io::Error::other)?;
        fs::rename(&temp, path)
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp);
    }
    result
}

pub(crate) struct DirectoryStage {
    path: PathBuf,
}

impl DirectoryStage {
    pub(crate) fn new(destination: &Path) -> io::Result<Self> {
        fs::create_dir_all(
            destination
                .parent()
                .ok_or_else(|| io::Error::other("destination has no parent"))?,
        )?;
        loop {
            let path = sibling(destination);
            match fs::create_dir(&path) {
                Ok(()) => return Ok(Self { path }),
                Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
                Err(error) => return Err(error),
            }
        }
    }

    pub(crate) fn path(&self) -> &Path {
        &self.path
    }

    pub(crate) fn publish(self, destination: &Path) -> io::Result<()> {
        // Reserve the backup name ourselves; do not overwrite an existing path.
        let backup = Self::new(destination)?;
        let previous = destination.try_exists()?;
        if previous {
            let old = backup.path.join("previous");
            fs::rename(destination, &old)?;
            if let Err(error) = fs::rename(&self.path, destination) {
                if let Err(rollback) = fs::rename(&old, destination) {
                    // Preserve the previous bundle for manual recovery.
                    let recovery = backup.path.clone();
                    std::mem::forget(backup);
                    return Err(io::Error::other(format!(
                        "{error}; rollback failed: {rollback}; previous bundle retained at {}",
                        recovery.display()
                    )));
                }
                return Err(error);
            }
        } else {
            fs::rename(&self.path, destination)?;
        }
        Ok(())
    }
}

impl Drop for DirectoryStage {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.path);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn unchanged_outputs_keep_their_timestamp_but_same_size_edits_are_written() {
        let stage = DirectoryStage::new(&std::env::temp_dir().join("tua-unchanged")).unwrap();
        let target = stage.path().join("output");
        let source = stage.path().join("input");
        let bytes = vec![1; 17000];
        fs::write(&source, &bytes).unwrap();
        write_if_changed(&target, &bytes).unwrap();
        let fixed = std::time::UNIX_EPOCH + std::time::Duration::from_secs(1_600_000_000);
        File::options()
            .write(true)
            .open(&target)
            .unwrap()
            .set_modified(fixed)
            .unwrap();
        write_if_changed(&target, &bytes).unwrap();
        copy(&source, &target).unwrap();
        assert_eq!(fs::metadata(&target).unwrap().modified().unwrap(), fixed);
        let mut changed = bytes.clone();
        changed[16999] = 2;
        write_if_changed(&target, &changed).unwrap();
        assert_eq!(fs::read(&target).unwrap(), changed);
        copy(&source, &target).unwrap();
        assert_eq!(fs::read(&target).unwrap(), bytes);
    }

    #[test]
    fn failed_write_preserves_previous_bytes_and_cleans_temporary_file() {
        let base = std::env::temp_dir().join("tua-atomic-test");
        let stage = DirectoryStage::new(&base).unwrap();
        let target = stage.path().join("file");
        fs::write(&target, "original").unwrap();
        assert!(write_with(&target, |file| {
            file.write_all(b"partial")?;
            Err(io::Error::other("injected write failure"))
        })
        .is_err());
        assert_eq!(fs::read_to_string(&target).unwrap(), "original");
        assert_eq!(fs::read_dir(stage.path()).unwrap().count(), 1);
        write(&target, "replacement").unwrap();
        assert_eq!(fs::read_to_string(target).unwrap(), "replacement");
    }

    #[test]
    fn copy_failure_preserves_previous_asset() {
        let stage = DirectoryStage::new(&std::env::temp_dir().join("tua-atomic-copy")).unwrap();
        let target = stage.path().join("asset");
        fs::write(&target, b"original").unwrap();
        assert!(copy(&stage.path().join("missing"), &target).is_err());
        assert_eq!(fs::read(&target).unwrap(), b"original");
        let source = stage.path().join("source");
        fs::write(&source, b"replacement").unwrap();
        copy(&source, &target).unwrap();
        assert_eq!(fs::read(target).unwrap(), b"replacement");
    }
}
