use crate::{Commands, HANDSHAKE, emit};
use anyhow::{Context, Result, bail};
use iroh::endpoint::{Connection, RecvStream, SendStream};
use std::{net::Ipv4Addr, time::Duration};
use tokio::{
    io::{AsyncWriteExt, copy},
    net::{TcpListener, TcpStream},
    task::JoinSet,
    time::{interval, timeout},
};

const SCREEN: u8 = 1;
const SSH: u8 = 2;
const CHECK: u8 = 3;
const LOOPBACK: Ipv4Addr = Ipv4Addr::LOCALHOST;
const MAX_STREAMS: usize = 8;

async fn bridge(mut tcp: TcpStream, mut send: SendStream, mut recv: RecvStream) -> Result<()> {
    tcp.set_nodelay(true)?;
    let (mut reader, mut writer) = tcp.split();
    let upstream = async {
        copy(&mut reader, &mut send).await?;
        send.finish()?;
        Ok::<_, anyhow::Error>(())
    };
    let downstream = async {
        copy(&mut recv, &mut writer).await?;
        writer.shutdown().await?;
        Ok::<_, anyhow::Error>(())
    };
    tokio::try_join!(upstream, downstream)?;
    Ok(())
}

async fn local(port: u16) -> Result<TcpStream> {
    Ok(timeout(Duration::from_secs(3), TcpStream::connect((LOOPBACK, port))).await??)
}

// The protocol has no field for a destination address or arbitrary port.
async fn handle(mut send: SendStream, mut recv: RecvStream, allowed: u8) -> Result<()> {
    let mut op = [0];
    timeout(HANDSHAKE, recv.read_exact(&mut op)).await??;
    match op[0] {
        SCREEN if allowed & SCREEN != 0 => bridge(local(5900).await?, send, recv).await,
        SSH if allowed & SSH != 0 => bridge(local(22).await?, send, recv).await,
        CHECK => {
            let (screen, ssh) = tokio::join!(
                async { allowed & SCREEN != 0 && local(5900).await.is_ok() },
                async { allowed & SSH != 0 && local(22).await.is_ok() }
            );
            let mask = ((screen as u8) * SCREEN) | ((ssh as u8) * SSH);
            send.write_all(&[mask, allowed]).await?;
            send.finish()?;
            Ok(())
        }
        _ => bail!("unsupported operation"),
    }
}

pub async fn serve(conn: Connection, allowed: u8) {
    // Limit how often a peer can cause connections to the local services.
    let mut pace = interval(Duration::from_millis(250));
    pace.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let mut tasks = JoinSet::new();
    loop {
        tokio::select! {
            streams = conn.accept_bi(), if tasks.len() < MAX_STREAMS => {
                let Ok((send, recv)) = streams else { break };
                pace.tick().await;
                tasks.spawn(handle(send, recv, allowed));
            }
            Some(_) = tasks.join_next(), if !tasks.is_empty() => {}
            _ = conn.closed() => break,
        }
    }
}

async fn forward(conn: Connection, socket: TcpStream, op: u8) -> Result<()> {
    let (mut send, recv) = timeout(HANDSHAKE, conn.open_bi()).await??;
    send.write_all(&[op]).await?;
    bridge(socket, send, recv).await
}

async fn probe(conn: &Connection) -> Result<(u8, u8)> {
    let (mut send, mut recv) = conn.open_bi().await?;
    send.write_all(&[CHECK]).await?;
    send.finish()?;
    let mut mask = [0; 2];
    recv.read_exact(&mut mask).await?;
    if !(1..=3).contains(&mask[1]) || mask[0] & !mask[1] != 0 {
        bail!("invalid capability mask");
    }
    Ok((mask[0], mask[1]))
}

// Keep the SSH host-key mapping stable. Never fall back to a different
// listener on a port collision. Screen Sharing gets an OS-assigned port.
async fn open_once(conn: Connection, op: u8) -> Result<()> {
    let peer = conn.remote_id();
    let port = if op == SSH {
        42000 + u16::from_be_bytes([peer.as_bytes()[0], peer.as_bytes()[1]]) % 3000
    } else {
        0
    };
    let listener = TcpListener::bind((LOOPBACK, port)).await?;
    emit(format!("port {op} {}", listener.local_addr()?.port()));
    let (socket, addr) = timeout(Duration::from_secs(15), listener.accept()).await??;
    drop(listener);
    if !addr.ip().is_loopback() {
        bail!("non-local connection");
    }
    emit(format!("accepted {op}"));
    // The local handoff is complete. A later socket error belongs to this
    // stream, not to another pending launch of the same service.
    let _ = forward(conn, socket, op).await;
    Ok(())
}

pub async fn client(conn: Connection, input: &mut Commands) -> Result<()> {
    let mut route = None;
    let mut ticker = interval(Duration::from_secs(2));
    let mut tasks = JoinSet::new();
    let (mask, allowed) = timeout(HANDSHAKE, probe(&conn)).await??;
    emit(format!("online {mask}"));
    loop {
        tokio::select! {
            command = input.recv() => {
                match command.context("parent exited")?.as_str() {
                    "check" => {
                        let (available, current) = timeout(HANDSHAKE, probe(&conn)).await??;
                        if current != allowed { bail!("permissions changed"); }
                        emit(format!("services {available}"));
                    }
                    command @ ("open 1" | "open 2") => {
                        if tasks.len() >= MAX_STREAMS { emit("unavailable"); continue; }
                        let op = if command == "open 1" { SCREEN } else { SSH };
                        if allowed & op == 0 { emit(format!("denied {op}")); continue; }
                        let stream = conn.clone();
                        tasks.spawn(async move {
                            if open_once(stream, op).await.is_err() { emit(format!("ended {op}")); }
                        });
                    }
                    _ => bail!("invalid local command"),
                }
            }
            _ = ticker.tick() => {
                let direct = conn.paths().iter().find(|p| p.is_selected()).map(|p| p.is_ip());
                if direct != route {
                    route = direct;
                    emit(match direct {
                        Some(true) => "direct",
                        Some(false) => "relayed",
                        None => "switching",
                    });
                }
            }
            Some(_) = tasks.join_next(), if !tasks.is_empty() => {}
            _ = conn.closed() => bail!("disconnected"),
        }
    }
}
