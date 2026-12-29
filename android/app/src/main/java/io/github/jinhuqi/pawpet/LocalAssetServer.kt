package io.github.jinhuqi.pawpet

import android.content.res.AssetManager
import java.io.BufferedInputStream
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.concurrent.Executors

// Lightweight 127.0.0.1 loopback HTTP/1.1 server supporting real HTTP 206 Partial Content Range requests
// so Chromium WebView <video> seeks cleanly (e.g. 走路.webm 2.6s..7.6s) on all Android 8–15 devices!
class LocalAssetServer(private val assets: AssetManager) {
    private var serverSocket: ServerSocket? = null
    private val pool = Executors.newCachedThreadPool()
    @Volatile private var running = false

    var port: Int = 0
        private set

    val baseUrl: String
        get() = "http://127.0.0.1:$port"

    fun start() {
        if (running) return
        val ss = ServerSocket(0, 24, InetAddress.getByName("127.0.0.1"))
        serverSocket = ss
        port = ss.localPort
        running = true
        pool.execute {
            while (running) {
                try {
                    val client = ss.accept()
                    pool.execute { handleClient(client) }
                } catch (_: Exception) {
                    if (!running) break
                }
            }
        }
    }

    fun stop() {
        running = false
        try { serverSocket?.close() } catch (_: Exception) {}
        serverSocket = null
        pool.shutdownNow()
    }

    private fun handleClient(socket: Socket) {
        socket.use { s ->
            s.soTimeout = 5000
            val reader = BufferedReader(InputStreamReader(s.getInputStream()))
            val reqLine = reader.readLine() ?: return
            val parts = reqLine.split(" ")
            if (parts.size < 2) return
            val rawPath = parts[1].substringBefore("?").removePrefix("/")
            val assetPath = URLDecoder.decode(rawPath, "UTF-8")
            if (assetPath.contains("..")) return

            var rangeHeader: String? = null
            while (true) {
                val line = reader.readLine() ?: break
                if (line.isEmpty()) break
                if (line.startsWith("Range:", ignoreCase = true)) {
                    rangeHeader = line.substringAfter(":").trim()
                }
            }

            val out = s.getOutputStream()
            val mime = mimeType(assetPath)

            // Try zero-copy AssetFileDescriptor first (for uncompressed .webm / .webp)
            try {
                assets.openFd(assetPath).use { afd ->
                    val total = afd.length
                    var start = 0L
                    var end = total - 1
                    var isPartial = false

                    if (rangeHeader != null && rangeHeader.startsWith("bytes=")) {
                        val spec = rangeHeader.removePrefix("bytes=").substringBefore(",")
                        val dash = spec.indexOf('-')
                        if (dash >= 0) {
                            val sStr = spec.substring(0, dash).trim()
                            val eStr = spec.substring(dash + 1).trim()
                            if (sStr.isNotEmpty()) start = sStr.toLongOrNull() ?: 0L
                            if (eStr.isNotEmpty()) end = minOf(total - 1, eStr.toLongOrNull() ?: (total - 1))
                            if (start <= end && start < total) isPartial = true
                        }
                    }

                    val contentLen = end - start + 1
                    val headers = StringBuilder()
                    if (isPartial) {
                        headers.append("HTTP/1.1 206 Partial Content\r\n")
                        headers.append("Content-Range: bytes $start-$end/$total\r\n")
                    } else {
                        headers.append("HTTP/1.1 200 OK\r\n")
                    }
                    headers.append("Content-Type: $mime\r\n")
                    headers.append("Accept-Ranges: bytes\r\n")
                    headers.append("Content-Length: $contentLen\r\n")
                    headers.append("Access-Control-Allow-Origin: *\r\n")
                    headers.append("Connection: close\r\n\r\n")
                    out.write(headers.toString().toByteArray())

                    afd.createInputStream().use { fis ->
                        if (start > 0) skipFully(fis, start)
                        copyFixed(fis, out, contentLen)
                    }
                    out.flush()
                    return
                }
            } catch (_: Exception) {
                // Fallback for compressed text assets (.html / .json / .js)
            }

            try {
                val bytes = assets.open(assetPath).use { it.readBytes() }
                val headers = "HTTP/1.1 200 OK\r\n" +
                    "Content-Type: $mime\r\n" +
                    "Content-Length: ${bytes.size}\r\n" +
                    "Access-Control-Allow-Origin: *\r\n" +
                    "Connection: close\r\n\r\n"
                out.write(headers.toByteArray())
                out.write(bytes)
                out.flush()
            } catch (_: Exception) {
                out.write("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray())
                out.flush()
            }
        }
    }

    private fun skipFully(stream: java.io.InputStream, bytesToSkip: Long) {
        var remaining = bytesToSkip
        val buf = ByteArray(8192)
        while (remaining > 0) {
            val skipped = stream.skip(remaining)
            if (skipped > 0) {
                remaining -= skipped
            } else {
                val r = stream.read(buf, 0, minOf(buf.size.toLong(), remaining).toInt())
                if (r <= 0) break
                remaining -= r
            }
        }
    }

    private fun copyFixed(src: java.io.InputStream, dst: OutputStream, length: Long) {
        val bis = BufferedInputStream(src, 32768)
        val buf = ByteArray(32768)
        var remaining = length
        while (remaining > 0) {
            val toRead = minOf(buf.size.toLong(), remaining).toInt()
            val n = bis.read(buf, 0, toRead)
            if (n <= 0) break
            dst.write(buf, 0, n)
            remaining -= n
        }
    }

    private fun mimeType(path: String): String = when {
        path.endsWith(".webm", true) -> "video/webm"
        path.endsWith(".webp", true) -> "image/webp"
        path.endsWith(".html", true) -> "text/html; charset=utf-8"
        path.endsWith(".js", true) -> "application/javascript; charset=utf-8"
        path.endsWith(".json", true) -> "application/json; charset=utf-8"
        path.endsWith(".png", true) -> "image/png"
        else -> "application/octet-stream"
    }
}
