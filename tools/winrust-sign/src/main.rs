//! Signs WinRust release manifests for the auto-updater (src/update).
//!   winrust-sign keygen <public key out>   new key pair; the private key goes to %USERPROFILE%\.winrust\update-signing.key
//!   winrust-sign sign <file> <signature out>
//!   winrust-sign verify <file> <signature> <public key hex | public key file>   exit 0 only when the signature matches
//! The private key never goes into the repository. Lose it and installed copies can no longer be updated automatically
//! (they would need a new installer with a new public key): keep a backup somewhere offline.
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use std::{env, fs, path::PathBuf, process::exit};

fn key_path() -> PathBuf {
    env::var_os("WINRUST_SIGNING_KEY").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(env::var_os("USERPROFILE").unwrap_or_default()).join(r".winrust\update-signing.key"))
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn unhex<const N: usize>(s: &str) -> Option<[u8; N]> {
    let s = s.trim();
    (s.len() == N * 2).then_some(())?;
    let v: Option<Vec<u8>> = (0..s.len()).step_by(2).map(|i| u8::from_str_radix(s.get(i..i + 2)?, 16).ok()).collect();
    v?.try_into().ok()
}

/// The same check the installer makes (src/update/manifest.rs `verify`): the exact bytes, the public key in hex.
fn verify(data: &[u8], sig_hex: &str, key_hex: &str) -> Result<(), &'static str> {
    let key = VerifyingKey::from_bytes(&unhex::<32>(key_hex).ok_or("bad public key")?).map_err(|_| "bad public key")?;
    let sig = Signature::from_bytes(&unhex::<64>(sig_hex).ok_or("bad signature format")?);
    key.verify(data, &sig).map_err(|_| "signature does not match this public key")
}

fn fail(m: &str) -> ! {
    eprintln!("winrust-sign: {m}");
    exit(1)
}

fn load() -> SigningKey {
    let p = key_path();
    let s = fs::read_to_string(&p).unwrap_or_else(|e| fail(&format!("{}: {e}", p.display())));
    let b: Vec<u8> = (0..64).step_by(2).filter_map(|i| s.trim().get(i..i + 2).and_then(|h| u8::from_str_radix(h, 16).ok())).collect();
    SigningKey::from_bytes(&b.try_into().unwrap_or_else(|_| fail("the key file is damaged")))
}

fn main() {
    let a: Vec<String> = env::args().skip(1).collect();
    match a.iter().map(String::as_str).collect::<Vec<_>>().as_slice() {
        ["keygen", out] => {
            let p = key_path();
            if p.exists() {
                fail(&format!("{} already exists: refusing to replace a key that installed copies trust", p.display()));
            }
            let mut seed = [0u8; 32];
            getrandom::getrandom(&mut seed).unwrap_or_else(|e| fail(&e.to_string()));
            let k = SigningKey::from_bytes(&seed);
            fs::create_dir_all(p.parent().unwrap()).unwrap_or_else(|e| fail(&e.to_string()));
            fs::write(&p, hex(&seed)).unwrap_or_else(|e| fail(&e.to_string()));
            fs::write(out, hex(k.verifying_key().as_bytes()) + "\n").unwrap_or_else(|e| fail(&e.to_string()));
            println!("private key: {} (back it up offline)\npublic key: {out}", p.display());
        }
        ["sign", file, out] => {
            let data = fs::read(file).unwrap_or_else(|e| fail(&format!("{file}: {e}")));
            fs::write(out, hex(&load().sign(&data).to_bytes()) + "\n").unwrap_or_else(|e| fail(&e.to_string()));
        }
        ["verify", file, sig, key] => {
            let data = fs::read(file).unwrap_or_else(|e| fail(&format!("{file}: {e}")));
            let sig = fs::read_to_string(sig).unwrap_or_else(|e| fail(&format!("{sig}: {e}")));
            // a key given as a path (update-key.pub) or as the 64 hex characters themselves
            let key = if unhex::<32>(key).is_some() { key.to_string() } else { fs::read_to_string(key).unwrap_or_else(|e| fail(&format!("{key}: {e}"))) };
            match verify(&data, &sig, &key) {
                Ok(()) => println!("ok: {file} is signed by {}", key.trim()),
                Err(e) => fail(e),
            }
        }
        _ => fail("usage: winrust-sign keygen <public key out> | sign <file> <signature out> | verify <file> <signature> <public key>"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(b: &[u8]) -> String {
        b.iter().map(|x| format!("{x:02x}")).collect()
    }

    #[test]
    fn verify_accepts_own_signature_only() {
        let k = SigningKey::from_bytes(&[7; 32]);
        let other = SigningKey::from_bytes(&[8; 32]);
        let data = b"winrust-manifest 1\nversion v0.8.3.1\n";
        let sig = hex(&k.sign(data).to_bytes());
        assert!(verify(data, &sig, &hex(k.verifying_key().as_bytes())).is_ok());
        assert!(verify(data, &sig, &hex(other.verifying_key().as_bytes())).is_err(), "another key");
        assert!(verify(b"changed", &sig, &hex(k.verifying_key().as_bytes())).is_err(), "other bytes");
        assert!(verify(data, "zz", &hex(k.verifying_key().as_bytes())).is_err(), "bad signature");
    }
}
