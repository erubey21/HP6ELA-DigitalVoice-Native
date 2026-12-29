/* SPDX-License-Identifier: GPL-3.0-or-later
 * Emulación, fuera de macOS, de las declaraciones obsoletas del SDK de macOS 27 que afectan a C/POSIX.
 * Se usa con «-include Lab/compat/macos-sdk-deprecations.h -Werror» para detectar en Linux lo que el SDK de Apple
 * rechazaría con -Werror,-Wdeprecated-declarations (en 0.4.0, sprintf en test_dmr.c). En macOS no hace falta: el SDK real
 * ya marca estas funciones. Lista tomada de los atributos __deprecated_msg / __API_DEPRECATED de los encabezados del SDK
 * (stdio.h, unistd.h, stdlib.h). */
#ifndef HP6ELA_MACOS_SDK_DEPRECATIONS_H
#define HP6ELA_MACOS_SDK_DEPRECATIONS_H
#if !defined(__APPLE__)
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/types.h>
#include <unistd.h>
#ifdef __cplusplus
extern "C" {
#endif
/* Misma firma que en glibc: la redeclaración solo añade el atributo (error con -Werror, como en el SDK de Apple). */
__attribute__((deprecated("macOS SDK: use snprintf"))) int sprintf(char*, const char*, ...);
__attribute__((deprecated("macOS SDK: use vsnprintf"))) int vsprintf(char*, const char*, va_list);
#ifdef __cplusplus
}
#endif
/* Obsoletas o retiradas en el SDK de Apple con firmas distintas entre libc: cualquier uso es un error. */
#ifndef __cplusplus  /* <cstdio> y <cstdlib> de C++ las nombran en «using ::…»: en C++ solo se comprueba sprintf/vsprintf */
#pragma GCC poison tmpnam tempnam mktemp syscall valloc vfork gets
#endif
#endif
#endif
