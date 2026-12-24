//go:build android && arm64

package imscore

/*
#cgo CFLAGS: -I${SRCDIR}/../../../third_party/opencore-amr/prebuilt/android-arm64/include
#cgo LDFLAGS: ${SRCDIR}/../../../third_party/opencore-amr/prebuilt/android-arm64/lib/libopencore-amrnb.a -lm
#include <stdlib.h>
#include <opencore-amrnb/interf_enc.h>
#include <opencore-amrnb/interf_dec.h>
*/
import "C"

import (
	"encoding/binary"
	"fmt"
	"sync"
	"unsafe"
)

// RFC 4867 Table 1: AMR-NB speech/SID payload byte lengths indexed by frame type (0..8).
var amrNBFrameSpeechBytes = [16]int{
	0:  12, // 4.75 kbps
	1:  13, // 5.15 kbps
	2:  15, // 5.90 kbps
	3:  17, // 6.70 kbps
	4:  19, // 7.40 kbps
	5:  20, // 7.95 kbps
	6:  26, // 10.2 kbps
	7:  31, // 12.2 kbps (MR122)
	8:  5,  // AMR SID comfort noise
	15: 0,  // NO_DATA
}

// amrNBCodec owns independent AMR-NB encoder and decoder states for Android arm64.
type amrNBCodec struct {
	mu      sync.Mutex
	encoder unsafe.Pointer
	decoder unsafe.Pointer
}

// AMRNBAvailable reports that AMR-NB is compiled and active on Android arm64.
func AMRNBAvailable() bool { return true }

func newAMRNBCodec() (*amrNBCodec, error) {
	codec := &amrNBCodec{
		encoder: C.Encoder_Interface_init(0),
		decoder: C.Decoder_Interface_init(),
	}
	if codec.encoder == nil || codec.decoder == nil {
		codec.close()
		return nil, fmt.Errorf("imscore: initialize AMR-NB codec")
	}
	return codec, nil
}

// encode converts one 20 ms, 8 kHz, mono PCM frame (320 bytes) into one RFC 4867
// octet-aligned AMR-NB RTP payload (Mode 7 / 12.2 kbps).
func (c *amrNBCodec) encode(pcm []byte) ([]byte, error) {
	if len(pcm) != 320 {
		return nil, fmt.Errorf("imscore: AMR-NB requires 160 PCM samples, got %d bytes", len(pcm))
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.encoder == nil {
		return nil, fmt.Errorf("imscore: AMR-NB encoder is closed")
	}
	var samples [160]C.short
	for index := range samples {
		samples[index] = C.short(int16(binary.LittleEndian.Uint16(pcm[index*2:])))
	}
	var storage [64]C.uchar
	length := int(C.Encoder_Interface_Encode(c.encoder, C.MR122, &samples[0], &storage[0], 1))
	if length <= 1 || length > len(storage) {
		return nil, fmt.Errorf("imscore: AMR-NB encoder returned %d bytes", length)
	}
	payload := make([]byte, length+1)
	payload[0] = 0xf0 // CMR=15 (no mode request)
	copy(payload[1:], C.GoBytes(unsafe.Pointer(&storage[0]), C.int(length)))
	return payload, nil
}

// decode converts an RFC 4867 octet-aligned AMR-NB RTP payload (modes 0..7,
// SID comfort noise mode 8, or NO_DATA mode 15) into 320 bytes of 8 kHz PCM.
func (c *amrNBCodec) decode(payload []byte) ([]byte, error) {
	if len(payload) < 2 {
		return nil, fmt.Errorf("imscore: truncated AMR-NB RTP payload")
	}
	toc := payload[1]
	if toc&0x80 != 0 {
		return nil, fmt.Errorf("imscore: multi-frame AMR-NB RTP is not supported")
	}
	frameType := int((toc >> 3) & 0x0f)
	if frameType == 15 {
		return make([]byte, 320), nil
	}
	if frameType > 8 {
		return nil, fmt.Errorf("imscore: unsupported AMR-NB frame type %d", frameType)
	}
	speechBytes := amrNBFrameSpeechBytes[frameType]
	needLen := 2 + speechBytes // CMR + ToC + speech bytes
	if len(payload) < needLen {
		return nil, fmt.Errorf("imscore: truncated AMR-NB mode-%d frame", frameType)
	}
	bfi := C.int(0)
	if toc&0x04 == 0 {
		bfi = 1
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.decoder == nil {
		return nil, fmt.Errorf("imscore: AMR-NB decoder is closed")
	}
	frame := C.CBytes(payload[1:needLen])
	defer C.free(frame)
	var samples [160]C.short
	C.Decoder_Interface_Decode(c.decoder, (*C.uchar)(frame), &samples[0], bfi)
	pcm := make([]byte, 320)
	for index, sample := range samples {
		binary.LittleEndian.PutUint16(pcm[index*2:], uint16(int16(sample)))
	}
	return pcm, nil
}

func (c *amrNBCodec) close() {
	if c == nil {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.encoder != nil {
		C.Encoder_Interface_exit(c.encoder)
		c.encoder = nil
	}
	if c.decoder != nil {
		C.Decoder_Interface_exit(c.decoder)
		c.decoder = nil
	}
}
