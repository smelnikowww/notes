package com.smelnikowww.notes

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.eclipse.jgit.api.Git
import org.eclipse.jgit.revwalk.RevWalk
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

@RunWith(AndroidJUnit4::class)
class BridgeInstrumentedTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun newDir(prefix: String): File {
        val dir = File(context.cacheDir, "$prefix-${System.nanoTime()}")
        dir.mkdirs()
        return dir
    }

    private fun run7z(
        args: Array<String>,
        password: String?,
        workDir: String? = null,
    ): Array<String> {
        return SevenZipNative.execute(arrayOf("7zz") + args, password, workDir)
    }

    @Test
    fun sevenZipJniCreatesVerifiesListsAndExtractsEncryptedArchive() {
        val root = newDir("7z")
        val stage = File(root, "stage").apply { mkdirs() }
        File(stage, "README.md").writeText("# Notes\n")
        File(stage, "заметка.txt").writeText("Привет, мир!\n")
        val attachments = File(stage, "Вложения").apply { mkdirs() }
        File(attachments, "550e8400-e29b-41d4-a716-446655440000.pdf").writeBytes(ByteArray(64) { it.toByte() })
        val archive = File(root, "Заметки.7z")
        val password = "Jni-Integration-Password-2026!"

        val create = run7z(
            arrayOf("a", "-t7z", "-p", "-mhe=on", "-y", archive.absolutePath, "."),
            password,
            stage.absolutePath,
        )
        assertEquals("create stderr=${create[2]} out=${create[1]}", "0", create[0])
        assertTrue(archive.exists())
        assertTrue(archive.length() > 0)

        val test = run7z(arrayOf("t", "-t7z", "-y", archive.absolutePath), password)
        assertEquals("test stderr=${test[2]} out=${test[1]}", "0", test[0])

        val noPasswordProbe = run7z(arrayOf("l", "-slt", "-t7z", "-y", archive.absolutePath), null)
        assertNotEquals("headers must not be readable without password", "0", noPasswordProbe[0])

        val wrongPassword = run7z(arrayOf("t", "-t7z", "-y", archive.absolutePath), "wrong-password")
        assertNotEquals("wrong password must fail", "0", wrongPassword[0])

        val list = run7z(arrayOf("l", "-slt", "-t7z", "-y", archive.absolutePath), password)
        assertEquals("list stderr=${list[2]} out=${list[1]}", "0", list[0])
        assertTrue(list[1].contains("7zAES"))
        assertTrue(list[1].contains("Encrypted = +"))
        assertTrue(list[1].contains("Path = заметка.txt"))
        assertFalse(list[1].contains("Path = stage"))

        val outDir = File(root, "out").apply { mkdirs() }
        val extract = run7z(arrayOf("x", "-t7z", "-y", "-o${outDir.absolutePath}", archive.absolutePath), password)
        assertEquals("extract stderr=${extract[2]} out=${extract[1]}", "0", extract[0])
        assertEquals("Привет, мир!\n", File(outDir, "заметка.txt").readText())
        assertArrayEquals(
            ByteArray(64) { it.toByte() },
            File(outDir, "Вложения/550e8400-e29b-41d4-a716-446655440000.pdf").readBytes(),
        )
    }


    @Test
    fun sevenZipJniCreatesAndExtractsPlainArchive() {
        val root = newDir("7z-plain")
        val source = File(root, "note.txt").apply { writeText("plain content") }
        val archive = File(root, "plain.7z")

        val create = run7z(
            arrayOf("a", "-t7z", "-y", archive.absolutePath, source.absolutePath),
            null,
        )
        assertEquals("create stderr=${create[2]} out=${create[1]}", "0", create[0])
        assertTrue(archive.exists())

        val test = run7z(arrayOf("t", "-t7z", "-y", archive.absolutePath), null)
        assertEquals("test stderr=${test[2]} out=${test[1]}", "0", test[0])

        val list = run7z(arrayOf("l", "-slt", "-t7z", "-y", archive.absolutePath), null)
        assertEquals("list stderr=${list[2]} out=${list[1]}", "0", list[0])
        assertTrue(list[1].contains("Path = note.txt"))
        assertFalse(list[1].contains("7zAES"))

        val outDir = File(root, "out").apply { mkdirs() }
        val extract = run7z(
            arrayOf("x", "-t7z", "-y", "-o${outDir.absolutePath}", archive.absolutePath),
            null,
        )
        assertEquals("extract stderr=${extract[2]} out=${extract[1]}", "0", extract[0])
        assertEquals("plain content", File(outDir, "note.txt").readText())
    }

    private fun repoArgs(repoDir: File, token: String = ""): MutableMap<String, Any?> {
        return mutableMapOf(
            "repoDir" to repoDir.absolutePath,
            "branch" to "main",
            "username" to "x-access-token",
            "token" to token,
        )
    }

    @Test
    fun jgitBridgeSyncFlowAndTrim() {
        val root = newDir("git")
        val bare = File(root, "remote.git")
        Git.init().setBare(true).setDirectory(bare).setInitialBranch("main").call().close()

        val bridge = GitBridge()
        val workA = File(root, "a").apply { mkdirs() }
        val argsA = repoArgs(workA)
        argsA["remoteUrl"] = bare.absolutePath
        bridge.execute("initRepository", argsA)

        val archiveA = File(workA, "Заметки.7z")
        val source1 = File(root, "src1.bin").apply { writeText("v1") }
        assertTrue(
            bridge.execute(
                "commitFile",
                mapOf(
                    "repoDir" to workA.absolutePath,
                    "sourcePath" to source1.absolutePath,
                    "relativePath" to "Заметки.7z",
                    "message" to "init",
                ),
            ) as Boolean,
        )
        bridge.execute("push", argsA)
        assertTrue(archiveA.exists())

        @Suppress("UNCHECKED_CAST")
        var snapshot = bridge.execute("fetchAndInspect", argsA + ("localStateChanges" to false)) as Map<String, Any?>
        assertEquals("upToDate", snapshot["relation"])

        val workB = File(root, "b").apply { mkdirs() }
        val argsB = repoArgs(workB)
        argsB["remoteUrl"] = bare.absolutePath
        bridge.execute("initRepository", argsB)
        assertEquals("v1", File(workB, "Заметки.7z").readText())

        val source2 = File(root, "src2.bin").apply { writeText("v2-from-b") }
        bridge.execute(
            "commitFile",
            mapOf(
                "repoDir" to workB.absolutePath,
                "sourcePath" to source2.absolutePath,
                "relativePath" to "Заметки.7z",
                "message" to "b update",
            ),
        )
        bridge.execute("push", argsB)

        snapshot = bridge.execute("fetchAndInspect", argsA + ("localStateChanges" to false)) as Map<String, Any?>
        assertEquals("remoteAhead", snapshot["relation"])
        bridge.execute("resetToRemote", argsA)
        assertEquals("v2-from-b", File(workA, "Заметки.7z").readText())

        // Diverged histories + force-with-lease.
        val sourceA = File(root, "srcA.bin").apply { writeText("a-local") }
        bridge.execute(
            "commitFile",
            mapOf(
                "repoDir" to workA.absolutePath,
                "sourcePath" to sourceA.absolutePath,
                "relativePath" to "Заметки.7z",
                "message" to "a update",
            ),
        )
        val sourceB2 = File(root, "srcB2.bin").apply { writeText("b-second") }
        bridge.execute(
            "commitFile",
            mapOf(
                "repoDir" to workB.absolutePath,
                "sourcePath" to sourceB2.absolutePath,
                "relativePath" to "Заметки.7z",
                "message" to "b second",
            ),
        )
        bridge.execute("push", argsB)

        snapshot = bridge.execute("fetchAndInspect", argsA + ("localStateChanges" to false)) as Map<String, Any?>
        assertEquals("diverged", snapshot["relation"])
        val expectedRemote = snapshot["remoteHead"] as String
        bridge.execute("forcePushWithLease", argsA + ("expectedRemoteSha" to expectedRemote))
        assertEquals("a-local", File(workA, "Заметки.7z").readText()) // local state became main

        // Trim: remote history becomes one orphan commit.
        bridge.execute("resetToRemote", argsB)
        snapshot = bridge.execute("fetchAndInspect", argsA + ("localStateChanges" to false)) as Map<String, Any?>
        assertEquals("upToDate", snapshot["relation"])
        val trimmed = bridge.execute("trimHistory", argsA + ("message" to "Trim history")) as String
        assertTrue(trimmed.isNotEmpty())

        Git.open(bare).use { git ->
            RevWalk(git.repository).use { rw ->
                val head = rw.parseCommit(git.repository.resolve("refs/heads/main"))
                assertEquals(0, head.parentCount)
            }
        }
        snapshot = bridge.execute("fetchAndInspect", argsA + ("localStateChanges" to false)) as Map<String, Any?>
        assertEquals("upToDate", snapshot["relation"])
        assertNotNull(archiveA)
    }
}
