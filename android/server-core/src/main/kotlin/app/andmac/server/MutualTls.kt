package app.andmac.server

import io.netty.bootstrap.ServerBootstrap
import io.netty.channel.Channel
import io.netty.channel.ChannelHandlerContext
import io.netty.channel.ChannelInboundHandlerAdapter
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
import javax.net.ssl.SSLPeerUnverifiedException
import javax.net.ssl.X509TrustManager

/**
 * Mutual TLS with pinned client certificates. Ktor's SSL connector only accepts a static trust store, but
 * our trust set changes at runtime (pair / unpair), so each accepted connection gets our own [SslHandler]
 * in place of Ktor's before any byte is read. Handshake rule: the client certificate must already be
 * paired, or a pairing window must be open (then only /pair is usable, enforced per request).
 */
internal class MutualTls(identity: TlsIdentity, pairing: PairingManager) {
    private val trust = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) {
            val fp = TlsIdentity.sha256Hex(chain[0].encoded)
            if (!pairing.isPaired(fp) && !pairing.windowOpen) throw CertificateException("unpaired client")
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
                        c.pipeline().remove(this)
                        c.fireChannelActive()
                    }
                })
                ctx.fireChannelRead(msg)
            }
        })
    }

    companion object {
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
