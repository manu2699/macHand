package app.machand.server

import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.BasicConstraints
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.asn1.x509.GeneralName
import org.bouncycastle.asn1.x509.GeneralNames
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import java.io.File
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date

/**
 * Self-signed server identity. The Mac pins [fingerprintHex] (SHA-256 of the DER certificate)
 * and ignores CA validation entirely (docs/decisions/001-transport.md, layer 3).
 */
class TlsIdentity(val keyStore: KeyStore, val certificate: X509Certificate) {
    /** Fresh copy each call: JCA APIs may zero the array they are given. */
    val password: CharArray get() = PASSWORD.copyOf()
    val alias: String get() = ALIAS
    val fingerprintHex: String get() = sha256Hex(certificate.encoded)

    companion object {
        const val ALIAS = "andmac"
        // Keystore protects nothing the app file system does not already protect; fixed password.
        private val PASSWORD: CharArray = "andmac-p0".toCharArray()

        fun generate(): TlsIdentity {
            val kpg = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1")) }
            val kp = kpg.generateKeyPair()
            val name = X500Name("CN=andmac-device")
            val notBefore = Date(System.currentTimeMillis() - 24L * 3600_000)
            val notAfter = Date(System.currentTimeMillis() + 3650L * 24 * 3600_000)
            val builder = JcaX509v3CertificateBuilder(
                name, BigInteger(64, SecureRandom()), notBefore, notAfter, name, kp.public,
            )
            builder.addExtension(Extension.basicConstraints, true, BasicConstraints(false))
            // Clients pin the fingerprint, but some stacks insist on a SAN; accept any host name.
            builder.addExtension(
                Extension.subjectAlternativeName, false,
                GeneralNames(GeneralName(GeneralName.dNSName, "andmac.local")),
            )
            val signer = JcaContentSignerBuilder("SHA256withECDSA").build(kp.private)
            val cert = JcaX509CertificateConverter().getCertificate(builder.build(signer))
            val ks = KeyStore.getInstance("PKCS12").apply {
                load(null, null)
                setKeyEntry(ALIAS, kp.private, PASSWORD.copyOf(), arrayOf(cert))
            }
            return TlsIdentity(ks, cert)
        }

        fun loadOrCreate(file: File): TlsIdentity {
            if (file.exists()) {
                runCatching {
                    val ks = KeyStore.getInstance("PKCS12")
                    file.inputStream().use { ks.load(it, PASSWORD.copyOf()) }
                    return TlsIdentity(ks, ks.getCertificate(ALIAS) as X509Certificate)
                }
            }
            val id = generate()
            file.parentFile?.mkdirs()
            file.outputStream().use { id.keyStore.store(it, PASSWORD.copyOf()) }
            return id
        }

        fun sha256Hex(bytes: ByteArray): String =
            MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    }
}
