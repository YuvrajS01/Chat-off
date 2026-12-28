package io.github.yuvrajs01.tacitly

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Plays a voice while it is still coming in, as AAC frames with ADTS headers.
 * One at a time. A little is saved up first, so that a late piece is not heard.
 */
class VoicePlayer(messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private var now: Voice? = null

    init {
        MethodChannel(messenger, "tacitly/voice").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    stop()
                    now = Voice().also { it.start() }
                    result.success(null)
                }
                "feed" -> {
                    now?.pieces?.offer(call.arguments as ByteArray)
                    result.success(null)
                }
                // Answers once everything has been heard.
                "end" -> {
                    val v = now
                    if (v == null) result.success(null)
                    else {
                        v.done = { main.post { result.success(null) } }
                        v.pieces.offer(END)
                        if (v.over) v.finished()
                    }
                }
                "stop" -> { stop(); result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    fun stop() {
        now?.let { it.quit = true; it.interrupt() }
        now = null
    }

    private class Voice : Thread("voice") {
        val pieces = LinkedBlockingQueue<ByteArray>(200)
        @Volatile var quit = false
        @Volatile var over = false
        @Volatile var done: (() -> Unit)? = null
        private var codec: MediaCodec? = null
        private var track: AudioTrack? = null
        private var saved = 0 // bytes of sound before we begin
        private var written = 0L
        private var bytesPerSecond = 32000

        @Synchronized fun finished() {
            done?.invoke()
            done = null
        }

        override fun run() {
            try {
                while (!quit) {
                    val p = pieces.poll(10, TimeUnit.SECONDS) ?: break
                    if (p === END) break
                    frames(p)
                }
                if (!quit) rest()
            } catch (_: Exception) {
                // Damaged sound is not worth more than silence.
            } finally {
                try { codec?.release() } catch (_: Exception) {}
                try { track?.release() } catch (_: Exception) {}
                over = true
                finished()
            }
        }

        private fun frames(b: ByteArray) {
            var i = 0
            while (i + 7 <= b.size && !quit) {
                if (b[i].toInt() and 0xff != 0xff || b[i + 1].toInt() and 0xf0 != 0xf0) return
                val head = if (b[i + 1].toInt() and 1 == 1) 7 else 9
                val size = (b[i + 3].toInt() and 3 shl 11) or (b[i + 4].toInt() and 0xff shl 3) or (b[i + 5].toInt() and 0xff shr 5)
                if (size <= head || i + size > b.size) return
                val c = codec ?: open(b[i + 2].toInt() and 0xff, b[i + 3].toInt() and 0xff) ?: return
                val slot = c.dequeueInputBuffer(200_000)
                if (slot >= 0) {
                    c.getInputBuffer(slot)!!.apply { clear(); put(b, i + head, size - head) }
                    c.queueInputBuffer(slot, 0, size - head, 0, 0)
                }
                drain(c, 0)
                i += size
            }
        }

        /** Set up from the first header: what kind of AAC, how fast, how many channels. */
        private fun open(b2: Int, b3: Int): MediaCodec? {
            val rate = RATES.getOrNull(b2 shr 2 and 15) ?: return null
            val channels = (b2 and 1 shl 2) or (b3 shr 6)
            if (channels != 1 && channels != 2) return null
            val kind = (b2 shr 6) + 1
            val config = (kind shl 11) or ((b2 shr 2 and 15) shl 7) or (channels shl 3)
            val f = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, channels)
            f.setByteBuffer("csd-0", ByteBuffer.wrap(byteArrayOf((config shr 8).toByte(), config.toByte())))
            val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            codec = c
            c.configure(f, null, null, 0)
            c.start()
            return c
        }

        private fun drain(c: MediaCodec, wait: Long): Boolean {
            val info = MediaCodec.BufferInfo()
            while (true) {
                val slot = c.dequeueOutputBuffer(info, wait)
                if (slot == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) { sound(c.outputFormat); continue }
                if (slot < 0) return false
                val pcm = ByteArray(info.size)
                c.getOutputBuffer(slot)!!.apply { position(info.offset); get(pcm) }
                c.releaseOutputBuffer(slot, false)
                play(pcm)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return true
            }
        }

        private fun sound(f: MediaFormat) {
            if (track != null) return
            val rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            val mask = if (f.getInteger(MediaFormat.KEY_CHANNEL_COUNT) == 2) AudioFormat.CHANNEL_OUT_STEREO else AudioFormat.CHANNEL_OUT_MONO
            bytesPerSecond = rate * 2 * f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            track = AudioTrack(
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build(),
                AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_16BIT).setChannelMask(mask).build(),
                bytesPerSecond * 2, AudioTrack.MODE_STREAM, 0,
            )
        }

        private fun play(pcm: ByteArray) {
            val t = track ?: return
            t.write(pcm, 0, pcm.size) // waits when two seconds are saved up
            written += pcm.size
            saved += pcm.size
            if (t.playState != AudioTrack.PLAYSTATE_PLAYING && saved > bytesPerSecond * 6 / 10) t.play()
        }

        /** Whatever is still inside, up to the last word. */
        private fun rest() {
            val c = codec ?: return
            val slot = c.dequeueInputBuffer(500_000)
            if (slot >= 0) {
                c.queueInputBuffer(slot, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                for (i in 0..5) if (drain(c, 100_000)) break
            }
            val t = track ?: return
            if (t.playState != AudioTrack.PLAYSTATE_PLAYING) t.play()
            t.stop() // plays what was written, then ends
            val frames = written / (bytesPerSecond / t.sampleRate)
            var last = -1
            while (!quit) {
                val at = t.playbackHeadPosition
                if (at >= frames || at == last) break
                last = at
                sleep(150)
            }
        }
    }

    private companion object {
        val END = ByteArray(0)
        val RATES = listOf(96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350)
    }
}
