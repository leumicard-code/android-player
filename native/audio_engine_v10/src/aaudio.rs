// ============================================================================
// aaudio.rs — Direct Native Android AAudio C API Bindings (`libaaudio.so`)
// Outputs pure 32-Bit Float (`AAUDIO_FORMAT_PCM_FLOAT`) directly to Android HAL
// ============================================================================

#![allow(non_camel_case_types, dead_code)]

use std::ffi::c_void;

pub type aaudio_result_t = i32;
pub type aaudio_direction_t = i32;
pub type aaudio_format_t = i32;
pub type aaudio_sharing_mode_t = i32;
pub type aaudio_performance_mode_t = i32;
pub type aaudio_data_callback_result_t = i32;
pub type aaudio_usage_t = i32;
pub type aaudio_content_type_t = i32;
pub type aaudio_stream_state_t = i32;

pub const AAUDIO_OK: aaudio_result_t = 0;
pub const AAUDIO_DIRECTION_OUTPUT: aaudio_direction_t = 0;
pub const AAUDIO_FORMAT_PCM_FLOAT: aaudio_format_t = 2;
pub const AAUDIO_SHARING_MODE_SHARED: aaudio_sharing_mode_t = 1;
pub const AAUDIO_PERFORMANCE_MODE_LOW_LATENCY: aaudio_performance_mode_t = 12;
pub const AAUDIO_CALLBACK_RESULT_CONTINUE: aaudio_data_callback_result_t = 0;
pub const AAUDIO_USAGE_MEDIA: aaudio_usage_t = 1;
pub const AAUDIO_CONTENT_TYPE_MUSIC: aaudio_content_type_t = 2;

pub const AAUDIO_STREAM_STATE_STARTING: aaudio_stream_state_t = 3;
pub const AAUDIO_STREAM_STATE_STARTED: aaudio_stream_state_t = 4;
pub const AAUDIO_STREAM_STATE_PAUSED: aaudio_stream_state_t = 6;
pub const AAUDIO_STREAM_STATE_STOPPED: aaudio_stream_state_t = 10;
pub const AAUDIO_STREAM_STATE_DISCONNECTED: aaudio_stream_state_t = 13;

#[repr(C)]
pub struct AAudioStreamBuilder {
    _private: [u8; 0],
}

#[repr(C)]
pub struct AAudioStream {
    _private: [u8; 0],
}

pub type AAudioStream_dataCallback = extern "C" fn(
    stream: *mut AAudioStream,
    user_data: *mut c_void,
    audio_data: *mut c_void,
    num_frames: i32,
) -> aaudio_data_callback_result_t;

pub type AAudioStream_errorCallback =
    extern "C" fn(stream: *mut AAudioStream, user_data: *mut c_void, error: aaudio_result_t);

#[cfg(target_os = "android")]
#[link(name = "aaudio")]
extern "C" {
    pub fn AAudio_createStreamBuilder(builder: *mut *mut AAudioStreamBuilder) -> aaudio_result_t;
    pub fn AAudioStreamBuilder_delete(builder: *mut AAudioStreamBuilder) -> aaudio_result_t;
    pub fn AAudioStreamBuilder_setDirection(
        builder: *mut AAudioStreamBuilder,
        direction: aaudio_direction_t,
    );
    pub fn AAudioStreamBuilder_setSharingMode(
        builder: *mut AAudioStreamBuilder,
        sharing_mode: aaudio_sharing_mode_t,
    );
    pub fn AAudioStreamBuilder_setSampleRate(builder: *mut AAudioStreamBuilder, sample_rate: i32);
    pub fn AAudioStreamBuilder_setChannelCount(
        builder: *mut AAudioStreamBuilder,
        channel_count: i32,
    );
    pub fn AAudioStreamBuilder_setFormat(
        builder: *mut AAudioStreamBuilder,
        format: aaudio_format_t,
    );
    pub fn AAudioStreamBuilder_setPerformanceMode(
        builder: *mut AAudioStreamBuilder,
        mode: aaudio_performance_mode_t,
    );
    pub fn AAudioStreamBuilder_setUsage(builder: *mut AAudioStreamBuilder, usage: aaudio_usage_t);
    pub fn AAudioStreamBuilder_setContentType(
        builder: *mut AAudioStreamBuilder,
        content_type: aaudio_content_type_t,
    );
    pub fn AAudioStreamBuilder_setDataCallback(
        builder: *mut AAudioStreamBuilder,
        callback: AAudioStream_dataCallback,
        user_data: *mut c_void,
    );
    pub fn AAudioStreamBuilder_setErrorCallback(
        builder: *mut AAudioStreamBuilder,
        callback: AAudioStream_errorCallback,
        user_data: *mut c_void,
    );
    pub fn AAudioStreamBuilder_openStream(
        builder: *mut AAudioStreamBuilder,
        stream: *mut *mut AAudioStream,
    ) -> aaudio_result_t;
    pub fn AAudioStream_requestStart(stream: *mut AAudioStream) -> aaudio_result_t;
    pub fn AAudioStream_requestPause(stream: *mut AAudioStream) -> aaudio_result_t;
    pub fn AAudioStream_requestStop(stream: *mut AAudioStream) -> aaudio_result_t;
    pub fn AAudioStream_close(stream: *mut AAudioStream) -> aaudio_result_t;
    pub fn AAudioStream_getSampleRate(stream: *mut AAudioStream) -> i32;
    pub fn AAudioStream_getState(stream: *mut AAudioStream) -> aaudio_stream_state_t;
}
