package com.smelnikowww.notes

object SevenZipNative {
    init {
        System.loadLibrary("7zzjni")
    }

    @JvmStatic
    external fun execute(
        args: Array<String>,
        password: String?,
        workingDirectory: String?,
    ): Array<String>
}
