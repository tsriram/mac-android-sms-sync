package com.smsync

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.math.BigInteger
import java.net.InetAddress
import java.net.ServerSocket
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.spec.ECGenParameterSpec
import java.util.Date
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLServerSocketFactory
import javax.security.auth.x500.X500Principal

/** App-local, non-exportable identity. Rotation requires explicit pairing again. */
object TlsIdentity {
    private const val ALIAS = "smsync-tls-ec-v1"

    @Synchronized
    private fun keyStore(): KeyStore {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        if (!store.containsAlias(ALIAS)) {
            KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").apply {
                initialize(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                    .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                    // Conscrypt passes the TLS transcript digest to NONEwithECDSA.
                    .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256, KeyProperties.DIGEST_SHA384, KeyProperties.DIGEST_SHA512)
                    .setCertificateSubject(X500Principal("CN=SMSync"))
                    .setCertificateSerialNumber(BigInteger(128, SecureRandom()).add(BigInteger.ONE))
                    .setCertificateNotBefore(Date(0))
                    .setCertificateNotAfter(Date(4_102_444_800_000L)) // 2100; identity is pinned, not a public CA certificate.
                    .build())
            }.generateKeyPair()
        }
        return store
    }

    fun fingerprint(): String = MessageDigest.getInstance("SHA-256")
        .digest(keyStore().getCertificate(ALIAS).encoded)
        .joinToString("") { "%02x".format(it) }

    fun socketFactory(): SSLServerSocketFactory {
        val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
        managers.init(keyStore(), null)
        val context = SSLContext.getInstance("TLS")
        context.init(managers.keyManagers, null, SecureRandom())
        return ModernTlsSocketFactory(context.serverSocketFactory)
    }
}

/** Restrict protocols on every NanoHTTPD listener, including the unbound socket. */
internal class ModernTlsSocketFactory(private val delegate: SSLServerSocketFactory) : SSLServerSocketFactory() {
    private fun secure(socket: ServerSocket): ServerSocket = (socket as SSLServerSocket).apply {
        enabledProtocols = supportedProtocols.filter { it == "TLSv1.2" || it == "TLSv1.3" }.toTypedArray()
        require(enabledProtocols.isNotEmpty()) { "TLS 1.2 or newer is required" }
        needClientAuth = false // Client authorization uses a random credential inside pinned TLS.
    }
    override fun createServerSocket(): ServerSocket = secure(delegate.createServerSocket())
    override fun createServerSocket(port: Int): ServerSocket = secure(delegate.createServerSocket(port))
    override fun createServerSocket(port: Int, backlog: Int): ServerSocket = secure(delegate.createServerSocket(port, backlog))
    override fun createServerSocket(port: Int, backlog: Int, address: InetAddress): ServerSocket = secure(delegate.createServerSocket(port, backlog, address))
    override fun getDefaultCipherSuites(): Array<String> = delegate.defaultCipherSuites
    override fun getSupportedCipherSuites(): Array<String> = delegate.supportedCipherSuites
}
