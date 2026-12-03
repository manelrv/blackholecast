// Host unit test of src/bhc_mf_error.h (the Windows decoder's mapping of
// Media Foundation HRESULTs to BHC_ERR_*).
//   cc -I../src test_mf_errors.c -o /tmp/test_mf_errors && /tmp/test_mf_errors
#include <stdio.h>

#include "bhc_mf_error.h"

static int fails = 0;

static void expect(const char* name, unsigned long hr, int want) {
  int got = bhc_mf_open_error_code(hr);
  if (got != want) {
    printf("FAIL %s (0x%08lx): got %d want %d\n", name, hr, got, want);
    fails++;
  }
}

int main(void) {
  const int U = BHC_ERR_UNSUPPORTED_FORMAT, D = BHC_ERR_DECODE;
  // The codec and container failures: unsupported format.
  expect("MF_E_UNSUPPORTED_BYTESTREAM_TYPE", 0xC00D36C4ul, U);  // a non-audio file
  expect("MF_E_INVALIDMEDIATYPE", 0xC00D36B4ul, U);
  expect("MF_E_TOPO_CODEC_NOT_FOUND", 0xC00D5212ul, U);
  expect("MF_E_UNSUPPORTED_FORMAT", 0xC00D3E98ul, U);
  expect("MF_E_INVALID_FORMAT", 0xC00D3E8Cul, U);
  expect("MF_E_INVALID_FILE_FORMAT", 0xC00D36BEul, U);
  expect("MF_E_CANNOT_PARSE_BYTESTREAM", 0xC00D36F0ul, U);
  expect("MF_E_INVALIDSTREAMNUMBER", 0xC00D36B3ul, U);
  // Environment failures: decode error, never "unsupported format".
  expect("sharing violation", 0x80070020ul, D);
  expect("access denied", 0x80070005ul, D);
  expect("E_ACCESSDENIED", 0x80070005ul, D);
  expect("out of memory", 0x8007000Eul, D);
  expect("E_OUTOFMEMORY", 0x8007000Eul, D);
  expect("COM changed mode", 0x80010106ul, D);  // RPC_E_CHANGED_MODE
  expect("MF_E_PLATFORM_NOT_INITIALIZED", 0xC00D36B0ul, D);
  expect("E_FAIL", 0x80004005ul, D);
  expect("S_OK", 0, D);
  // 64-bit unsigned long: the high bits of a sign-extended HRESULT are ignored.
  expect("sign-extended codec not found", 0xFFFFFFFFC00D5212ul, U);
  printf(fails ? "FAIL %d\n" : "OK\n", fails);
  return fails ? 1 : 0;
}
