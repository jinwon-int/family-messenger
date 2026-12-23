//! The bytes a host exchanges with the MLS facade for one application message
//! (#177 §3.6; the facade's `split_identity` and `frame_decrypt`,
//! `DECRYPT_FORMAT` 2). Each label is `u32 LE length ‖ bytes`, the payload
//! follows as is. This crate does not link the facade: the host calls
//! `Device::encrypt` / `Device::decrypt` with these bytes itself.

/// `Device::encrypt` input: `u32 LE room_len ‖ room ‖ u32 LE client_len ‖
/// client ‖ plaintext`. The facade binds `client_id` into the AAD; hosts pass
/// their device identity (review H1).
pub fn encrypt_input(room: &str, client_id: &str, plaintext: &[u8]) -> Vec<u8> {
    let mut input = Vec::with_capacity(8 + room.len() + client_id.len() + plaintext.len());
    push_identity(&mut input, room.as_bytes());
    push_identity(&mut input, client_id.as_bytes());
    input.extend_from_slice(plaintext);
    input
}

/// `Device::decrypt` input: `u32 LE room_len ‖ room ‖ ciphertext`.
pub fn decrypt_input(room: &str, ciphertext: &[u8]) -> Vec<u8> {
    let mut input = Vec::with_capacity(4 + room.len() + ciphertext.len());
    push_identity(&mut input, room.as_bytes());
    input.extend_from_slice(ciphertext);
    input
}

/// `Device::decrypt` output → `(sender device, plaintext)`: `u32 LE device_len
/// ‖ device ‖ u32 LE client_id_len ‖ client_id ‖ plaintext`; the facade already
/// enforced client_id == device. `None` when a label is cut short.
pub fn decrypt_output(output: &[u8]) -> Option<(Vec<u8>, Vec<u8>)> {
    let mut at = 0;
    let sender = read_identity(output, &mut at)?;
    let _client = read_identity(output, &mut at)?;
    Some((sender, output[at..].to_vec()))
}

fn push_identity(out: &mut Vec<u8>, part: &[u8]) {
    out.extend_from_slice(&(part.len() as u32).to_le_bytes());
    out.extend_from_slice(part);
}

fn read_identity(bytes: &[u8], at: &mut usize) -> Option<Vec<u8>> {
    let end = at.checked_add(4)?;
    if bytes.len() < end { return None; }
    let len = u32::from_le_bytes(bytes[*at..end].try_into().ok()?) as usize;
    *at = end.checked_add(len)?;
    if bytes.len() < *at { return None; }
    Some(bytes[end..*at].to_vec())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The exact bytes: lengths count bytes (not characters), little-endian,
    /// room before client.
    #[test]
    fn inputs_are_the_labels_then_the_payload() {
        assert_eq!(encrypt_input("family", "bot-1", b"hi"), b"\x06\0\0\0family\x05\0\0\0bot-1hi");
        assert_eq!(encrypt_input("방", "", b""), b"\x03\0\0\0\xeb\xb0\xa9\0\0\0\0");
        assert_eq!(decrypt_input("family", b"\0ct"), b"\x06\0\0\0family\0ct");
    }

    #[test]
    fn output_gives_the_sender_and_the_plaintext() {
        let output = b"\x05\0\0\0bot-1\x05\0\0\0other\0\xffhi";
        assert_eq!(decrypt_output(output), Some((b"bot-1".to_vec(), b"\0\xffhi".to_vec())));
        assert_eq!(decrypt_output(&output[..18]), Some((b"bot-1".to_vec(), Vec::new())), "an empty message");
        for cut in 0..18 {
            assert_eq!(decrypt_output(&output[..cut]), None, "cut at {cut}");
        }
    }

    /// Lengths past the end, or past `usize`, are rejected instead of
    /// panicking (L1-style arithmetic on untrusted lengths).
    #[test]
    fn overflowing_lengths_are_rejected() {
        assert_eq!(decrypt_output(b"\xff\xff\xff\xffxx"), None);
        assert_eq!(decrypt_output(b"\x01\0\0\0a\xff\xff\xff\xffxx"), None);
        let mut at = usize::MAX;
        assert_eq!(read_identity(b"\0\0\0\0", &mut at), None);
    }
}
