use std::{
    ffi::{CStr, c_char, c_void},
    ptr::NonNull,
};

unsafe extern "C" {
    fn espectro_capture_start(error: *mut c_char, error_length: usize) -> *mut c_void;
    fn espectro_capture_stop(capture: *mut c_void);
    fn espectro_capture_rate(capture: *const c_void) -> f64;
    fn espectro_capture_read(capture: *mut c_void, samples: *mut f32, length: usize) -> usize;
}

pub struct Capture(NonNull<c_void>);

impl Capture {
    pub fn start() -> Result<Self, String> {
        let mut error = [0; 256];
        // The bridge writes a NUL-terminated message when creation fails.
        let capture = unsafe { espectro_capture_start(error.as_mut_ptr(), error.len()) };
        NonNull::new(capture).map(Self).ok_or_else(|| unsafe {
            CStr::from_ptr(error.as_ptr())
                .to_string_lossy()
                .into_owned()
        })
    }

    pub fn sample_rate(&self) -> f64 {
        unsafe { espectro_capture_rate(self.0.as_ptr()) }
    }

    pub fn read(&mut self, samples: &mut [f32]) -> usize {
        unsafe { espectro_capture_read(self.0.as_ptr(), samples.as_mut_ptr(), samples.len()) }
    }
}

impl Drop for Capture {
    fn drop(&mut self) {
        unsafe { espectro_capture_stop(self.0.as_ptr()) };
    }
}
