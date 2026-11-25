use std::{
    collections::HashMap,
    path::Path,
    sync::{Arc, RwLock},
};

use libloading::Library;

type Search = unsafe extern "C" fn(*const u8, usize, *mut u8, usize) -> isize;

#[derive(Debug, PartialEq)]
enum Error {
    Load(String),
    Version(u32),
    MissingProvider,
    Provider(isize),
    InvalidOutput,
}

struct Provider {
    search: Search,
    _library: Library,
}

impl Provider {
    // Only load locally built, trusted experiment artifacts.
    fn load(path: &Path) -> Result<Self, Error> {
        let loaded = (|| unsafe {
            let library = Library::new(path)?;
            let version = library.get::<unsafe extern "C" fn() -> u32>(b"poc_abi_version")?();
            if version != 1 {
                return Ok(Err(Error::Version(version)));
            }
            let search = *library.get::<Search>(b"poc_search")?;
            Ok(Ok(Self {
                search,
                _library: library,
            }))
        })();
        loaded.map_err(|error: libloading::Error| Error::Load(error.to_string()))?
    }

    fn call(&self, query: &str) -> Result<String, Error> {
        let mut output = vec![0; 4128];
        // Both buffers are live and non-overlapping for the duration of the synchronous call.
        let count = unsafe {
            (self.search)(
                query.as_ptr(),
                query.len(),
                output.as_mut_ptr(),
                output.len(),
            )
        };
        let count = usize::try_from(count).map_err(|_| Error::Provider(count))?;
        let bytes = output.get(..count).ok_or(Error::InvalidOutput)?;
        String::from_utf8(bytes.to_vec()).map_err(|_| Error::InvalidOutput)
    }
}

#[derive(Default)]
struct Registry(RwLock<HashMap<String, Arc<Provider>>>);

impl Registry {
    fn register(&self, id: &str, provider: Provider) -> bool {
        use std::collections::hash_map::Entry;
        if let Entry::Vacant(entry) = self.0.write().unwrap().entry(id.to_owned()) {
            entry.insert(Arc::new(provider));
            return true;
        }
        false
    }

    fn select(&self, id: &str) -> Result<Arc<Provider>, Error> {
        self.0
            .read()
            .unwrap()
            .get(id)
            .cloned()
            .ok_or(Error::MissingProvider)
    }

    fn remove(&self, id: &str) -> bool {
        let removed = self.0.write().unwrap().remove(id);
        removed.is_some()
    }

    fn search(&self, id: &str, query: &str) -> Result<String, Error> {
        self.select(id)?.call(query)
    }
}

fn main() -> Result<(), Error> {
    let paths: Vec<_> = std::env::args_os().skip(1).collect();
    assert_eq!(
        paths.len(),
        2,
        "pass absolute paths to OFF and USDA libraries"
    );
    let off = Path::new(&paths[0]);
    let usda = Path::new(&paths[1]);
    let first = Registry::default();
    let second = Registry::default();

    assert!(first.register("off", Provider::load(off)?));
    assert!(first.register("usda", Provider::load(usda)?));
    assert!(!first.register("off", Provider::load(usda)?));
    assert!(second.register("off", Provider::load(off)?));
    let selected = first.select("off")?;
    let weak = Arc::downgrade(&selected);
    let (release, wait) = std::sync::mpsc::channel();
    std::thread::scope(|scope| -> Result<(), Error> {
        let pending = scope.spawn(move || {
            wait.recv().unwrap();
            selected.call("süt")
        });
        assert!(first.remove("off"));
        assert_eq!(first.search("off", ""), Err(Error::MissingProvider));
        assert!(first.register("off", Provider::load(usda)?));
        release.send(()).unwrap();
        assert_eq!(pending.join().unwrap()?, "off:süt");

        let mut concurrent = Vec::new();
        for _ in 0..8 {
            concurrent.push(scope.spawn(|| first.search("usda", "🍎")));
        }
        for result in concurrent {
            assert_eq!(result.join().unwrap()?, "usda:🍎");
        }
        Ok(())
    })?;
    assert!(weak.upgrade().is_none());
    assert_eq!(first.search("off", "")?, "usda:");
    assert_eq!(second.search("off", "")?, "off:");
    assert_eq!(
        first.search("usda", &"a".repeat(4097)),
        Err(Error::Provider(-1))
    );
    println!(
        "PASS direct native provider loading, isolation, replacement, typed error and concurrent calls"
    );
    Ok(())
}
