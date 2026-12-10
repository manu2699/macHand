package app.machand.server

import io.netty.bootstrap.ServerBootstrap
import io.netty.channel.Channel
import io.netty.channel.ChannelDuplexHandler
import io.netty.channel.ChannelHandlerContext
import io.netty.channel.ChannelPromise
import io.netty.channel.ChannelInboundHandlerAdapter
import io.netty.handler.codec.http2.Http2CodecUtil
import io.netty.handler.codec.http2.Http2ConnectionHandler
import io.netty.handler.codec.http2.Http2Settings
import io.netty.handler.ssl.ApplicationProtocolConfig
import io.netty.handler.ssl.ApplicationProtocolNames
import io.netty.handler.ssl.ClientAuth
import io.netty.handler.ssl.SslContext
import io.netty.handler.ssl.SslContextBuilder
import io.netty.handler.ssl.SslHandler
import io.netty.handler.ssl.SslProvider
import java.security.PrivateKey
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLPeerUnverifiedException
import javax.net.ssl.X509TrustManager

/**
 * Mutual TLS with pinned client certificates. Ktor's SSL connector only accepts a static trust store, but
 * our trust set changes at runtime (pair / unpair), so each accepted connection gets our own [SslHandler]
 * in place of Ktor's before any byte is read. Handshake rule: the client certificate must already be
 * paired, the one whose QR was just scanned, or a pairing window must be open (then only /pair and
 * /pair/scanned are usable, enforced per request).
 */
internal class MutualTls(identity: TlsIdentity, pairing: PairingManager) {
    private val trust = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {
            val fp = TlsIdentity.sha256Hex(chain[0].encoded)
            if (!pairing.isPaired(fp) && !pairing.windowOpen && !pairing.expects(fp)) throw CertificateException("unpaired client")
        }
        override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) =
            throw CertificateException("server side only")
        override fun getAcceptedIssuers() = emptyArray<X509Certificate>()
    }

    private val context: SslContext = SslContextBuilder
        .forServer(identity.keyStore.getKey(identity.alias, identity.password) as PrivateKey, identity.certificate)
        .sslProvider(SslProvider.JDK)
        .trustManager(trust)
        .clientAuth(ClientAuth.REQUIRE)
        .protocols("TLSv1.3")
        .applicationProtocolConfig(
            ApplicationProtocolConfig(
                ApplicationProtocolConfig.Protocol.ALPN,
                ApplicationProtocolConfig.SelectorFailureBehavior.NO_ADVERTISE,
                ApplicationProtocolConfig.SelectedListenerFailureBehavior.ACCEPT,
                ApplicationProtocolNames.HTTP_2, ApplicationProtocolNames.HTTP_1_1,
            ),
        )
        .build()

    fun install(bootstrap: ServerBootstrap) {
        bootstrap.handler(object : ChannelInboundHandlerAdapter() {
            override fun channelRead(ctx: ChannelHandlerContext, msg: Any) {
                // Added before Ktor's initializer, so it sits ahead of "ssl" and sees channelActive first.
                (msg as Channel).pipeline().addLast("andmac-tls-swap", object : ChannelInboundHandlerAdapter() {
                    override fun channelActive(c: ChannelHandlerContext) {
                        c.pipeline().replace("ssl", "ssl", SslHandler(context.newEngine(c.alloc())))
                        keepFlushing(c.channel())
                        c.pipeline().remove(this)
                        c.fireChannelActive()
                    }
                })
                ctx.fireChannelRead(msg)
            }
        })
    }

    /**
     * Ktor 3.0.3 over HTTP/2 can leave a response written but not flushed when it races the end of a read:
     * the bytes then sit until the client happens to send something else (seen as a 15 s stall on a 2-byte
     * range read). So every write is followed, [FLUSH_MS] later, by a flush from the tail of the connection's
     * pipeline; with nothing pending it does nothing.
     *
     * This used to be a timer (every 25 ms while the client talked, every 250 ms otherwise). A connected Mac
     * keeps an event stream open all day, so an idle phone woke four times a second per connection for
     * nothing (measured on the S23: 3.6 wakeups/s, about 19 CPU-s/h). Now an idle connection has no timer at
     * all; a heartbeat or a call event is a write, and flushes itself.
     */
    private fun keepFlushing(channel: Channel) {
        var widened = false
        var scheduled = false
        val flush = Runnable {
            scheduled = false
            if (!channel.isActive) return@Runnable
            if (!widened) widened = widenReceiveWindow(channel)
            channel.flush()
        }
        fun soon() {
            if (scheduled) return
            scheduled = true
            channel.eventLoop().schedule(flush, FLUSH_MS, TimeUnit.MILLISECONDS)
        }
        channel.pipeline().addAfter("ssl", "andmac-flush", object : ChannelDuplexHandler() {
            override fun channelRead(ctx: ChannelHandlerContext, msg: Any) {
                // The codec exists once ALPN is done; the window is widened on the first read that finds it.
                if (!widened) soon()
                ctx.fireChannelRead(msg)
            }

            override fun write(ctx: ChannelHandlerContext, msg: Any, promise: ChannelPromise) {
                ctx.write(msg, promise)
                soon()
            }
        })
        soon()
    }

    /**
     * Uploads crawl through HTTP/2's default 64 KB receive window, and Ktor has no setting for it: once ALPN
     * has put the codec in the pipeline, announce a bigger one. Returns false while there is no codec yet.
     */
    private fun widenReceiveWindow(channel: Channel): Boolean {
        val codec = channel.pipeline().get(Http2ConnectionHandler::class.java) ?: return false
        val context = channel.pipeline().context(codec)
        codec.encoder().writeSettings(context, Http2Settings().initialWindowSize(STREAM_WINDOW), context.newPromise())
        val connection = codec.connection()
        codec.decoder().flowController().incrementWindowSize(
            connection.connectionStream(), CONNECTION_WINDOW - Http2CodecUtil.DEFAULT_WINDOW_SIZE,
        )
        return true
    }

    companion object {
        private const val STREAM_WINDOW = 2 shl 20
        private const val CONNECTION_WINDOW = 8 shl 20
        private const val FLUSH_MS = 25L

        /** SHA-256 of the client's certificate on this connection (HTTP/2 streams live on child channels). */
        fun peerFingerprint(channel: Channel): String? {
            val ssl = generateSequence(channel) { it.parent() }.firstNotNullOfOrNull { it.pipeline().get(SslHandler::class.java) }
                ?: return null
            return try {
                TlsIdentity.sha256Hex(ssl.engine().session.peerCertificates[0].encoded)
            } catch (e: SSLPeerUnverifiedException) { null }
        }
    }
}
