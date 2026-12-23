use iroh::dns::{BoxIter, DnsError, DnsResolver, Resolver, TxtRecordData};
use n0_error::e;
use std::{
    net::{Ipv4Addr, Ipv6Addr, SocketAddr},
    pin::Pin,
    time::Duration,
};

type Lookup<T> = Pin<Box<dyn Future<Output = Result<BoxIter<T>, DnsError>> + Send>>;

// Get relay addresses through macOS getaddrinfo. A restricted process may not
// be allowed to create its own UDP DNS sockets even though HTTPS is available.
#[derive(Debug)]
pub struct SystemDns;

fn lookup<T: Send + 'static>(host: String, select: fn(SocketAddr) -> Option<T>) -> Lookup<T> {
    Box::pin(async move {
        let addresses = tokio::net::lookup_host((host, 0))
            .await
            .map_err(|_| e!(DnsError::NoResponse))?;
        let results: BoxIter<T> = Box::new(addresses.filter_map(select));
        Ok(results)
    })
}

impl Resolver for SystemDns {
    fn lookup_ipv4(&self, host: String) -> Lookup<Ipv4Addr> {
        lookup(host, |addr| match addr {
            SocketAddr::V4(addr) => Some(*addr.ip()),
            _ => None,
        })
    }

    fn lookup_ipv6(&self, host: String) -> Lookup<Ipv6Addr> {
        lookup(host, |addr| match addr {
            SocketAddr::V6(addr) => Some(*addr.ip()),
            _ => None,
        })
    }

    fn lookup_txt(&self, host: String) -> Lookup<TxtRecordData> {
        Box::pin(async move {
            let dns = DnsResolver::new();
            let records = dns.lookup_txt(host, Duration::from_secs(5)).await?;
            let result: BoxIter<_> = Box::new(records.collect::<Vec<_>>().into_iter());
            Ok(result)
        })
    }

    fn clear_cache(&self) {}

    fn reset(&self) -> Box<dyn Resolver> {
        Box::new(Self)
    }
}
