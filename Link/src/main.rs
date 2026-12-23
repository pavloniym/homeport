mod dns;
mod tunnel;

use anyhow::{Context, Result, bail, ensure};
use iroh::{
    Endpoint, EndpointId, SecretKey,
    address_lookup::PkarrResolver,
    endpoint::{
        AfterHandshakeOutcome, Connection, EndpointHooks, QuicTransportConfig, SendStream, presets,
    },
};
use std::{
    io::{self, BufRead, Write},
    sync::{Arc, OnceLock},
    time::Duration,
};
use subtle::ConstantTimeEq;
use tokio::{sync::mpsc, time::timeout};
use zeroize::Zeroizing;

const ALPN: &[u8] = b"homeport/2";
const PAIR: u8 = 0;
const WAIT: u8 = 1;
const ACCEPT: u8 = 2;
const HANDSHAKE: Duration = Duration::from_secs(8);
const CONFIRM: Duration = Duration::from_secs(120);
type Commands = mpsc::Receiver<String>;

// The only time an unknown key may complete a handshake is while the
// operator has explicitly opened a short-lived invitation.
#[derive(Clone, Debug, Default)]
struct Gate(Arc<OnceLock<EndpointId>>);

impl EndpointHooks for Gate {
    async fn after_handshake<'a>(&'a self, conn: &'a Connection) -> AfterHandshakeOutcome {
        if conn.alpn() == ALPN && self.0.get().is_none_or(|key| *key == conn.remote_id()) {
            AfterHandshakeOutcome::Accept
        } else {
            AfterHandshakeOutcome::Reject {
                error_code: 403u32.into(),
                reason: Vec::new(),
            }
        }
    }
}

// Anonymous pipe only. Closing the parent revokes all live sessions.
fn commands() -> Commands {
    let (tx, rx) = mpsc::channel(8);
    std::thread::spawn(move || {
        for line in io::stdin().lock().lines().map_while(Result::ok) {
            if line.len() > 256 || tx.try_send(line).is_err() {
                break;
            }
        }
        std::process::exit(0);
    });
    rx
}

fn emit(line: impl std::fmt::Display) {
    let mut output = io::stdout().lock();
    if writeln!(output, "{line}")
        .and_then(|_| output.flush())
        .is_err()
    {
        std::process::exit(0);
    }
}

fn bytes(value: &str) -> Result<[u8; 32]> {
    let mut data = [0; 32];
    hex::decode_to_slice(value, &mut data)?;
    Ok(data)
}

fn id(value: &str) -> Result<EndpointId> {
    Ok(EndpointId::from_bytes(&bytes(value)?)?)
}

fn permissions(value: &str) -> Result<u8> {
    let mask: u8 = value.parse()?;
    ensure!((1..=3).contains(&mask), "invalid permissions");
    Ok(mask)
}

// Verify the current TLS session, not a reusable fragment of a public key.
fn confirmation(conn: &Connection) -> Result<String> {
    let mut code = [0; 8];
    conn.export_keying_material(&mut code, b"EXPORTER-Homeport-Pairing-v2", ALPN)
        .map_err(|_| anyhow::anyhow!("no TLS confirmation"))?;
    Ok(hex::encode(code))
}

async fn read_invitation(conn: &Connection, token: &[u8; 32]) -> Result<SendStream> {
    let (mut send, mut recv) = conn.accept_bi().await?;
    let mut packet = Zeroizing::new([0; 33]);
    recv.read_exact(&mut packet[..]).await?;
    ensure!(
        packet[0] == PAIR && bool::from(token.ct_eq(&packet[1..])),
        "invalid invitation"
    );
    send.write_all(&[WAIT]).await?;
    Ok(send)
}

async fn invite(
    ep: &Endpoint,
    token: Zeroizing<[u8; 32]>,
    input: &mut Commands,
    gate: &Gate,
    mask: u8,
) -> Result<EndpointId> {
    for attempt in 0..6 {
        if attempt > 0 {
            tokio::time::sleep(Duration::from_secs(1)).await;
        }
        let incoming = ep.accept().await.context("endpoint closed")?;
        let Ok(Ok(conn)) = timeout(HANDSHAKE, incoming).await else {
            continue;
        };
        let Ok(Ok(mut send)) = timeout(HANDSHAKE, read_invitation(&conn, &token)).await else {
            conn.close(0u32.into(), b"denied");
            continue;
        };
        let peer = conn.remote_id();
        let fingerprint = hex::encode(peer.as_bytes());
        gate.0
            .set(peer)
            .map_err(|_| anyhow::anyhow!("invitation consumed"))?;
        emit(format!("confirm {fingerprint} {}", confirmation(&conn)?));
        let approval = tokio::select! {
            result = timeout(CONFIRM, input.recv()) => result?.context("no approval")?,
            _ = conn.closed() => bail!("client disconnected"),
        };
        ensure!(approval == format!("approve {fingerprint}"), "declined");
        // Swift must have persisted the approved identity in Keychain first.
        send.write_all(&[ACCEPT, mask]).await?;
        send.finish()?;
        emit(format!("trusted {fingerprint} {mask}"));
        tokio::spawn(tunnel::serve(conn, mask));
        return Ok(peer);
    }
    emit("limited");
    bail!("invitation closed")
}

async fn station(ep: &Endpoint, peer: EndpointId, mask: u8) -> Result<()> {
    let permits = Arc::new(tokio::sync::Semaphore::new(4));
    while let Some(incoming) = ep.accept().await {
        let Ok(permit) = permits.clone().try_acquire_owned() else {
            continue;
        };
        tokio::spawn(async move {
            if let Ok(Ok(conn)) = timeout(HANDSHAKE, incoming).await {
                // Recheck because pending handshakes may predate approval.
                if conn.remote_id() != peer {
                    conn.close(0u32.into(), b"denied");
                    return;
                }
                tunnel::serve(conn, mask).await;
            }
            drop(permit);
        });
    }
    bail!("endpoint closed")
}

async fn request(conn: &Connection, token: Zeroizing<[u8; 32]>) -> Result<()> {
    let (mut send, mut recv) = conn.open_bi().await?;
    send.write_all(&[PAIR]).await?;
    send.write_all(&token[..]).await?;
    send.finish()?;
    let mut ack = [0];
    timeout(HANDSHAKE, recv.read_exact(&mut ack)).await??;
    ensure!(ack == [WAIT], "invalid invitation");
    emit(format!("waiting {}", confirmation(conn)?));
    let mut grant = [0; 2];
    timeout(CONFIRM, recv.read_exact(&mut grant)).await??;
    ensure!(
        grant[0] == ACCEPT && (1..=3).contains(&grant[1]),
        "not approved"
    );
    emit(format!(
        "trusted {} {}",
        hex::encode(conn.remote_id().as_bytes()),
        grant[1]
    ));
    Ok(())
}

enum Mode {
    Invite(Zeroizing<[u8; 32]>, u8),
    Host(EndpointId, u8),
    Client(EndpointId, Option<Zeroizing<[u8; 32]>>),
}

fn configuration(line: Zeroizing<String>) -> Result<(SecretKey, Mode)> {
    let fields = line.split_ascii_whitespace().collect::<Vec<_>>();
    let mode = match fields.as_slice() {
        ["invite", _, token, mask] => {
            Mode::Invite(Zeroizing::new(bytes(token)?), permissions(mask)?)
        }
        ["host", _, peer, mask] => Mode::Host(id(peer)?, permissions(mask)?),
        ["pair", _, peer, token] => Mode::Client(id(peer)?, Some(Zeroizing::new(bytes(token)?))),
        ["client", _, peer] => Mode::Client(id(peer)?, None),
        _ => bail!("invalid configuration"),
    };
    let key = Zeroizing::new(bytes(fields[1])?);
    Ok((SecretKey::from_bytes(&key), mode))
}

async fn run() -> Result<()> {
    let mut input = commands();
    let (key, mode) = configuration(Zeroizing::new(input.recv().await.context("missing input")?))?;
    let gate = Gate::default();
    if let Mode::Host(peer, _) | Mode::Client(peer, _) = &mode {
        gate.0
            .set(*peer)
            .map_err(|_| anyhow::anyhow!("already configured"))?;
    }
    let endpoint = || {
        let transport = QuicTransportConfig::builder()
            .max_concurrent_bidi_streams(8u32.into())
            .max_concurrent_uni_streams(0u32.into())
            .build();
        let builder = Endpoint::builder(presets::N0)
            .secret_key(key.clone())
            .hooks(gate.clone())
            .transport_config(transport)
            .dns_resolver(iroh::dns::DnsResolver::custom(dns::SystemDns));
        if matches!(mode, Mode::Client(..)) {
            builder
                .clear_address_lookup()
                .address_lookup(PkarrResolver::n0_dns())
        } else {
            builder.alpns(vec![ALPN.to_vec()])
        }
    };
    let ep = match endpoint().bind().await {
        Ok(ep) => ep,
        Err(_) => endpoint().clear_ip_transports().bind().await?,
    };
    timeout(Duration::from_secs(35), ep.online()).await?;
    emit(format!("ready {}", hex::encode(ep.id().as_bytes())));

    match mode {
        Mode::Invite(token, mask) => {
            let peer = timeout(
                Duration::from_secs(300),
                invite(&ep, token, &mut input, &gate, mask),
            )
            .await??;
            station(&ep, peer, mask).await
        }
        Mode::Host(peer, mask) => station(&ep, peer, mask).await,
        Mode::Client(peer, token) => {
            let conn = timeout(Duration::from_secs(30), async {
                for delay in [2, 4] {
                    if let Ok(conn) = ep.connect(peer, ALPN).await {
                        return Ok(conn);
                    }
                    tokio::time::sleep(Duration::from_secs(delay)).await;
                }
                ep.connect(peer, ALPN).await
            })
            .await??;
            ensure!(conn.remote_id() == peer, "unexpected station");
            if let Some(token) = token {
                request(&conn, token).await?;
            }
            tunnel::client(conn, &mut input).await
        }
    }
}

#[tokio::main(worker_threads = 2)]
async fn main() {
    if run().await.is_err() {
        emit("disconnected");
        std::process::exit(1);
    }
}
