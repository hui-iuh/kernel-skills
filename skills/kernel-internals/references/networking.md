# Linux Kernel Networking Internals

## sk_buff — The Network Packet

`sk_buff` (socket buffer) is the central data structure for network packets.

```c
struct sk_buff {
    // Packet data pointers (head/data/tail/end define the buffer)
    unsigned char *head;   // start of allocated buffer
    unsigned char *data;   // start of packet data
    unsigned char *tail;   // end of packet data
    unsigned char *end;    // end of allocated buffer

    // Sizes
    unsigned int len;      // length of actual data (data to tail)
    unsigned int data_len; // length of paged data (for fragmented skbs)
    unsigned int truesize; // total size consumed from memory

    // Packet metadata
    __u16 protocol;        // ETH_P_IP, ETH_P_IPV6, etc.
    __u8  pkt_type;        // PACKET_HOST, PACKET_BROADCAST, etc.
    __u8  ip_summed;       // checksum state
    struct net_device *dev; // interface packet arrived on
    struct sock *sk;        // owning socket (NULL for forwarded packets)

    // Header pointers (set by network layers as packet ascends)
    union { /* l2 header */ };
    union { /* l3/network header */ };
    union { /* l4/transport header */ };

    // Timestamps, csum, GSO fields...
};
```

### Packet Data Manipulation

```c
// Access packet data
void *data = skb->data;                  // pointer to current start
unsigned int len = skb->len;             // current length

// Extend/shrink packet (move tail pointer)
void *tail = skb_put(skb, bytes);        // extend tail, return new tail
void *tail = skb_put_zero(skb, bytes);   // extend tail, zero-filled

// Prepend data (move data pointer backward — add header)
void *head = skb_push(skb, bytes);       // returns new data pointer

// Remove header (move data pointer forward)
void *data = skb_pull(skb, bytes);       // returns new data, or NULL

// Access header layers
struct ethhdr *eth = eth_hdr(skb);
struct iphdr *ip = ip_hdr(skb);
struct ipv6hdr *ip6 = ipv6_hdr(skb);
struct tcphdr *tcp = tcp_hdr(skb);
struct udphdr *udp = udp_hdr(skb);

// Set header pointers
skb_reset_mac_header(skb);
skb_set_network_header(skb, offset);
skb_set_transport_header(skb, offset);

// Check available headroom/tailroom
skb_headroom(skb)   // bytes before skb->data
skb_tailroom(skb)   // bytes after skb->tail
```

### Allocating and Freeing sk_buffs

```c
// Allocate a new skb with given size
struct sk_buff *skb = alloc_skb(size, GFP_KERNEL);
// or with head reserve:
struct sk_buff *skb = dev_alloc_skb(size);  // GFP_ATOMIC, for drivers

// Clone (share data, separate metadata)
struct sk_buff *clone = skb_clone(skb, GFP_ATOMIC);

// Copy (full independent copy)
struct sk_buff *copy = skb_copy(skb, GFP_ATOMIC);

// Free
kfree_skb(skb);         // decrement refcount, free when 0
consume_skb(skb);       // like kfree_skb but for "normal" consumption (no drop)
dev_kfree_skb(skb);     // for drivers
dev_kfree_skb_irq(skb); // from IRQ context
```

## Socket (`struct sock`)

```c
struct sock {
    // Basic
    __u16 sk_family;       // AF_INET, AF_INET6, AF_UNIX, etc.
    __u8  sk_protocol;     // IPPROTO_TCP, IPPROTO_UDP, etc.
    __u8  sk_type;         // SOCK_STREAM, SOCK_DGRAM, etc.
    int   sk_rcvbuf;       // receive buffer size
    int   sk_sndbuf;       // send buffer size
    int   sk_err;          // last error
    u32   sk_state;        // TCP state (TCP_ESTABLISHED, etc.)

    // Queues
    struct sk_buff_head sk_receive_queue;   // received packets
    struct sk_buff_head sk_write_queue;     // packets to send

    // Locks
    struct sock_common __sk_common;

    // Callbacks
    void (*sk_data_ready)(struct sock *sk);    // data available
    void (*sk_write_space)(struct sock *sk);   // write buffer available
    void (*sk_state_change)(struct sock *sk);  // state changed
    void (*sk_error_report)(struct sock *sk);  // error occurred

    void *sk_user_data;    // for BPF socket map usage
    void *sk_security;     // LSM security data
};
```

## TCP Receive Path

High-level flow for an incoming TCP segment:

```
NIC hardware interrupt
    → __napi_schedule() → netif_receive_skb()
        → ip_rcv() (IP layer)
            → tcp_v4_rcv() (TCP layer)
                → tcp_v4_do_rcv() or tcp_add_backlog()
                    → tcp_rcv_established() (for ESTABLISHED connections)
                        → tcp_data_queue() (add to receive queue)
                            → sk->sk_data_ready() (wake up reader)
```

Key functions:
```c
// Called when data arrives for established connection
tcp_rcv_established(struct sock *sk, struct sk_buff *skb)

// User calls read/recv → copy from sk_receive_queue to user buffer
tcp_recvmsg(struct sock *sk, struct msghdr *msg, size_t len, ...)
```

## Network Device Driver Interface

```c
struct net_device_ops {
    int (*ndo_open)(struct net_device *dev);        // ifconfig up
    int (*ndo_stop)(struct net_device *dev);        // ifconfig down
    netdev_tx_t (*ndo_start_xmit)(struct sk_buff *skb,
                                   struct net_device *dev);
    void (*ndo_tx_timeout)(struct net_device *dev, unsigned int txqueue);
    struct net_device_stats *(*ndo_get_stats)(struct net_device *dev);
    int (*ndo_set_mac_address)(struct net_device *dev, void *addr);
    // ... many more
};

// Receive packet from driver to network stack
netif_receive_skb(skb);
// or NAPI variant:
napi_gro_receive(&priv->napi, skb);

// Start/stop transmit queue
netif_start_queue(dev);
netif_stop_queue(dev);
netif_carrier_on(dev);
netif_carrier_off(dev);
```

## Netfilter Hooks

```c
// Hook points in packet path
NF_INET_PRE_ROUTING    // before routing decision
NF_INET_LOCAL_IN       // destined for local delivery
NF_INET_FORWARD        // being forwarded
NF_INET_LOCAL_OUT      // from local process
NF_INET_POST_ROUTING   // after routing, before TX

// Register a hook
static struct nf_hook_ops my_hook = {
    .hook     = my_hook_fn,
    .pf       = NFPROTO_IPV4,
    .hooknum  = NF_INET_PRE_ROUTING,
    .priority = NF_IP_PRI_FIRST,
};
nf_register_net_hook(&init_net, &my_hook);

// Hook function
static unsigned int my_hook_fn(void *priv,
                                struct sk_buff *skb,
                                const struct nf_hook_state *state)
{
    struct iphdr *ip = ip_hdr(skb);
    if (ip->protocol == IPPROTO_TCP)
        return NF_DROP;   // drop
    return NF_ACCEPT;     // accept
}
```

## Useful Networking Macros

```c
// Network byte order conversion
htons(x)   // host-to-network 16-bit
htonl(x)   // host-to-network 32-bit
ntohs(x)   // network-to-host 16-bit
ntohl(x)   // network-to-host 32-bit

// IP address manipulation
NIPQUAD(addr)     // print IPv4 in dotted notation
// Better: use %pI4 format specifier in printk: printk("%pI4", &addr)

// Ethernet constants
ETH_ALEN           // 6 (MAC address length)
ETH_HLEN           // 14 (Ethernet header length)
ETH_P_IP           // 0x0800
ETH_P_IPV6         // 0x86DD
ETH_P_ARP          // 0x0806

// IP protocol numbers
IPPROTO_TCP        // 6
IPPROTO_UDP        // 17
IPPROTO_ICMP       // 1
IPPROTO_ICMPV6     // 58
```

## Checksum Operations

```c
// Compute IP header checksum
iph->check = 0;
iph->check = ip_fast_csum(iph, iph->ihl);

// Compute UDP/TCP checksum
skb->csum = csum_partial(data, len, 0);

// Hardware checksum offload
skb->ip_summed = CHECKSUM_PARTIAL;  // let hardware finish it
skb->ip_summed = CHECKSUM_COMPLETE; // hardware already did it
skb->ip_summed = CHECKSUM_NONE;     // no checksum
```
