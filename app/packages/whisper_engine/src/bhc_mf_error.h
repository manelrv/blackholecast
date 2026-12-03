// Which Media Foundation failures mean "this file or codec is not supported
// here" (BHC_ERR_UNSUPPORTED_FORMAT) and which are anything else: a locked or
// unreadable file, no memory, COM or Media Foundation not usable (BHC_ERR_DECODE).
// Pure and header-only so tool/test_mf_errors.c checks it on any host; the
// values are those of mferror.h.
#ifndef BHC_MF_ERROR_H
#define BHC_MF_ERROR_H

#include "bhc_whisper.h"

#ifdef __cplusplus
extern "C" {
#endif

static inline int bhc_mf_open_error_code(unsigned long hr) {
  switch (hr & 0xFFFFFFFFul) {
    case 0xC00D36B2ul:  // MF_E_INVALIDREQUEST (no such audio stream)
    case 0xC00D36B3ul:  // MF_E_INVALIDSTREAMNUMBER (no audio stream)
    case 0xC00D36B4ul:  // MF_E_INVALIDMEDIATYPE
    case 0xC00D36B9ul:  // MF_E_NO_MORE_TYPES
    case 0xC00D36BEul:  // MF_E_INVALID_FILE_FORMAT
    case 0xC00D36C4ul:  // MF_E_UNSUPPORTED_BYTESTREAM_TYPE (not audio, or no container handler)
    case 0xC00D36F0ul:  // MF_E_CANNOT_PARSE_BYTESTREAM
    case 0xC00D3E8Cul:  // MF_E_INVALID_FORMAT
    case 0xC00D3E98ul:  // MF_E_UNSUPPORTED_FORMAT
    case 0xC00D5212ul:  // MF_E_TOPO_CODEC_NOT_FOUND (no decoder installed)
    case 0xC00D6D60ul:  // MF_E_TRANSFORM_TYPE_NOT_SET (decoder cannot output PCM)
      return BHC_ERR_UNSUPPORTED_FORMAT;
    default:
      return BHC_ERR_DECODE;
  }
}

#ifdef __cplusplus
}
#endif

#endif  // BHC_MF_ERROR_H
