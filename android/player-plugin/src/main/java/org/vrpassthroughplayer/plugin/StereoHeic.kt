package org.vrpassthroughplayer.plugin

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.OutputStream
import java.util.UUID
import kotlin.math.roundToInt

/** Two independently decodable HEVC stills. Apple spatial property UUIDs and units
 * match the reference pairs used by HeifPhotoInfo (position in micrometres). */
internal object StereoHeic {
    data class Eye(val config: ByteArray, val image: ByteArray)

    private fun bytes(block: DataOutputStream.() -> Unit): ByteArray {
        val out = ByteArrayOutputStream()
        DataOutputStream(out).block()
        return out.toByteArray()
    }

    private fun DataOutputStream.box(type: String, block: DataOutputStream.() -> Unit) {
        val body = bytes(block)
        writeInt(body.size + 8)
        writeBytes(type)
        write(body)
    }

    private fun DataOutputStream.property(id: String, block: DataOutputStream.() -> Unit) {
        box("uuid") {
            val uuid = UUID.fromString(id)
            writeLong(uuid.mostSignificantBits)
            writeLong(uuid.leastSignificantBits)
            block()
        }
    }

    /** MediaCodec supplies Annex B. Keep VPS/SPS/PPS in hvcC and length-prefix
     * the coded picture. Derive profile, compatibility and level from the SPS. */
    fun eye(stream: ByteArray): Eye {
        val units = ArrayList<ByteArray>()
        var from = -1
        var zeros = 0
        for (i in stream.indices) {
            if (stream[i] == 0.toByte()) { zeros++; continue }
            if (stream[i] == 1.toByte() && zeros >= 2) {
                if (from >= 0 && i-zeros > from) units.add(stream.copyOfRange(from,i-zeros))
                from = i+1
            }
            zeros = 0
        }
        require(from in 0 until stream.size)
        units.add(stream.copyOfRange(from,stream.size))
        fun type(nal: ByteArray) = (nal[0].toInt() ushr 1) and 63
        val sets = (32..34).map { kind -> units.first { type(it) == kind } }
        val sps = sets[1]
        val rbsp = bytes {
            var zeroRun = 0
            for (i in 2 until sps.size) {
                if (zeroRun >= 2 && sps[i].toInt() == 3) { zeroRun = 0; continue }
                writeByte(sps[i].toInt())
                zeroRun = if (sps[i].toInt() == 0) zeroRun+1 else 0
            }
        }
        val config = bytes {
            writeByte(1)
            write(rbsp,1,12)
            writeShort(0xf000)
            writeByte(0xfc)
            writeByte(0xfd) // 4:2:0
            writeShort(0xf8f8) // eight bits in each plane
            writeShort(0)
            writeByte(((((rbsp[0].toInt() shr 1) and 7)+1) shl 3) or ((rbsp[0].toInt() and 1) shl 2) or 3)
            writeByte(3)
            for (nal in sets) {
                require(nal.size in 2..65535)
                writeByte(0x80 or type(nal)); writeShort(1); writeShort(nal.size); write(nal)
            }
        }
        val picture = units.filter { type(it) in 0..31 }
        require(picture.isNotEmpty() && picture.all { type(it) in 16..21 })
        return Eye(config, bytes { for (nal in picture) { writeInt(nal.size); write(nal) } })
    }

    fun write(out: OutputStream, eyes: List<Eye>, w: Int, h: Int, focal: Double, baseline: Double) {
        require(eyes.size == 2 && w in 2..4096 && h in 2..4096 && focal/w in .1..1.99 && baseline in .015..0.25)
        val brand = bytes { box("ftyp") { writeBytes("heic"); writeInt(0); writeBytes("mif1heic") } }
        fun metadata(offset: Int) = bytes {
            box("meta") {
                writeInt(0)
                box("hdlr") { writeLong(0); writeBytes("pict"); write(ByteArray(13)) }
                box("pitm") { writeInt(0); writeShort(1) }
                box("iloc") {
                    writeInt(0); writeShort(0x4400); writeShort(2)
                    var pos = offset
                    for ((i,e) in eyes.withIndex()) {
                        writeShort(i+1); writeShort(0); writeShort(1)
                        writeInt(pos); writeInt(e.image.size); pos += e.image.size
                    }
                }
                box("iinf") {
                    writeInt(0); writeShort(2)
                    for (id in 1..2) box("infe") {
                        writeInt(2 shl 24); writeShort(id); writeShort(0); writeBytes("hvc1"); writeByte(0)
                    }
                }
                box("iprp") {
                    box("ipco") {
                        box("ispe") { writeInt(0); writeInt(w); writeInt(h) }
                        box("pixi") { writeInt(0); writeInt(0x03080808) }
                        box("colr") { writeBytes("nclx"); writeShort(1); writeShort(13); writeShort(1); writeByte(0) }
                        property("22cc04c7-d6d9-4e07-9d90-4eb6ecbaf3a3") {
                            writeInt(30 shl 8); writeInt((focal/w * (1 shl 30)).roundToInt())
                            writeInt(1 shl 29); writeInt(1 shl 29)
                        }
                        for (i in 0..1) property("4363e914-5b7d-4aab-97ae-bea69803b434") {
                            writeInt(0x10 or i)
                            if (i == 1) writeInt((baseline*1e6).roundToInt())
                        }
                        property("de225085-36cb-4365-8743-2f8705e7c78a") { writeInt(0) }
                        for (e in eyes) box("hvcC") { write(e.config) }
                    }
                    box("ipma") {
                        writeInt(0); writeInt(3)
                        for (i in 0..1) {
                            writeShort(i+1); writeByte(7)
                            for (v in intArrayOf(1,2,3,4,5+i,7,0x88+i)) writeByte(v)
                        }
                        writeShort(3); writeByte(1); writeByte(7)
                    }
                }
                box("grpl") {
                    box("ster") { writeInt(0); writeInt(3); writeInt(2); writeInt(1); writeInt(2) }
                }
            }
        }
        val meta = metadata(brand.size + metadata(0).size + 8)
        val info = checkNotNull(HeifPhotoInfo.readPrefix(brand+meta))
        check(info.stereo && info.width == w && info.height == h && info.horizontalFovDegrees != null)
        DataOutputStream(out).apply {
            write(brand); write(meta)
            writeInt(8+eyes.sumOf { it.image.size }); writeBytes("mdat")
            for (eye in eyes) write(eye.image)
        }
    }
}
