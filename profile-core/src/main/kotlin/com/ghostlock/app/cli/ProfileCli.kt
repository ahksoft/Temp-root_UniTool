package com.ghostlock.app.cli

import com.ghostlock.app.data.profile.ProfileCompiler
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Host-side counterpart of the app's `GhostLockProfile`: compiles one HOCON
 * kernel profile into the GLK1 binary the GhostLock native core reads, so an
 * adb-only workflow (see `cli/README.md`) never needs the app.
 *
 * Usage: profile-compiler <profile.conf> [out.glk1] [--fetch-deps]
 *
 * `--fetch-deps` downloads the profile's `include`d files plus the
 * `execution-*.conf` presets from the upstream assets dir into the profile's
 * directory, mirroring what the app downloads on device. Includes are
 * required; presets are best effort.
 */
object ProfileCli {
    private const val RAW =
        "https://raw.githubusercontent.com/YuKongA/ghostlock-app/main/app/src/main/assets/kernel_profiles/"
    private val INCLUDE = Regex("^\\s*include\\s+\"?([^\"\\s]+)\"?\\s*$")

    /** Route presets the compiler merges in; not every route file exists. */
    private val PRESETS = listOf(
        "execution-tuning.conf",
        "execution-tcp-zerocopy.conf",
        "execution-select-stack.conf",
        "execution-multicast-waiter.conf",
    )

    @JvmStatic
    fun main(args: Array<String>) {
        val positional = mutableListOf<String>()
        var fetchDeps = false
        for (arg in args) {
            when {
                arg == "--fetch-deps" -> fetchDeps = true
                arg.startsWith("--") -> usage("unknown option $arg")
                else -> positional.add(arg)
            }
        }
        if (positional.isEmpty() || positional.size > 2) usage(null)

        val profile = File(positional[0])
        if (!profile.isFile) fail("no such file: $profile")
        val dir = profile.parentFile
            ?: fail("profile must live in a directory")

        if (fetchDeps) fetchDependencies(dir, profile)

        val out = if (positional.size == 2) {
            File(positional[1])
        } else {
            File(dir, profile.name.removeSuffix(".conf") + ".glk1")
        }
        val bytes = try {
            ProfileCompiler.compile(profile)
        } catch (e: IllegalStateException) {
            fail(e.message ?: "compiling failed")
        } catch (e: IOException) {
            fail("cannot write ${out.absolutePath}: ${e.message}")
        }
        Files.write(out.toPath(), bytes)
        println("wrote ${out.absolutePath} (${bytes.size} bytes)")
    }

    private fun fetchDependencies(dir: File, profile: File) {
        val includes = profile.useLines(Charsets.UTF_8) { lines ->
            lines.mapNotNull { line -> INCLUDE.matchEntire(line)?.groupValues?.get(1) }.toList()
        }
        if (includes.isEmpty()) {
            println("profile has no includes; nothing to fetch")
            return
        }
        for (name in includes) {
            if (!download(File(dir, name), name)) {
                throw IOException("missing include $name (upstream 404)")
            }
        }
        for (preset in PRESETS) {
            download(File(dir, preset), preset) // optional
        }
    }

    /** @return false when upstream has no such file (404), which is normal for presets. */
    private fun download(target: File, name: String): Boolean {
        if (target.isFile && target.length() > 0) return true
        var conn: HttpURLConnection? = null
        try {
            conn = URL(RAW + name).openConnection() as HttpURLConnection
            conn.setRequestProperty("User-Agent", "TemporaryRootProfileCompiler")
            conn.connectTimeout = 10000
            conn.readTimeout = 10000
            val code = conn.responseCode
            if (code == 404) return false
            if (code != 200) throw IOException("HTTP $code for $name")
            if (!target.parentFile.isDirectory && !target.parentFile.mkdirs()) {
                throw IOException("cannot create ${target.parentFile}")
            }
            val tmp = File(target.parentFile, target.name + ".tmp")
            conn.inputStream.use { input ->
                FileOutputStream(tmp).use { output ->
                    input.copyTo(output)
                }
            }
            Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
            return true
        } finally {
            conn?.disconnect()
        }
    }

    private fun usage(error: String?) {
        if (error != null) System.err.println("profile-compiler: $error")
        System.err.println("usage: profile-compiler <profile.conf> [out.glk1] [--fetch-deps]")
        kotlin.system.exitProcess(2)
    }

    private fun fail(message: String): Nothing {
        System.err.println("profile-compiler: $message")
        kotlin.system.exitProcess(2)
    }
}
