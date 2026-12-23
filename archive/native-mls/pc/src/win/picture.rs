//! 화면 찍기와 그림 만들기.

use windows::core::GUID;
use windows::Win32::Foundation::HGLOBAL;
use windows::Win32::Graphics::Gdi::{
    BitBlt, CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, GdiFlush, GetDC, ReleaseDC, SelectObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB,
    CAPTUREBLT, DIB_RGB_COLORS, HBITMAP, HDC, HGDIOBJ, ROP_CODE, SRCCOPY,
};
use windows::Win32::Graphics::Imaging::{
    GUID_ContainerFormatJpeg, GUID_ContainerFormatPng, GUID_WICPixelFormat24bppBGR, GUID_WICPixelFormat32bppBGR, IWICBitmapSource, IWICImagingFactory,
    WICBitmapDitherTypeNone, WICBitmapEncoderNoCache, WICBitmapInterpolationModeHighQualityCubic, WICBitmapPaletteTypeCustom,
};
use windows::Win32::System::Com::StructuredStorage::CreateStreamOnHGlobal;
use windows::Win32::System::Com::{STATFLAG_NONAME, STATSTG, STREAM_SEEK_SET};

use super::os_error;
use crate::desktop::{DeskError, DeskResult, Picture};
use crate::geometry::{Pixels, Rect};

/// 글자가 또렷한 PNG 가 먼저다. 사진이 많아 이보다 커지면 JPEG 로 보낸다(집 회선의 올리기 속도).
const PNG_LIMIT: usize = 900 * 1024;

struct ScreenDc(HDC);
impl Drop for ScreenDc {
    fn drop(&mut self) {
        unsafe { ReleaseDC(None, self.0) };
    }
}

struct MemoryDc(HDC);
impl Drop for MemoryDc {
    fn drop(&mut self) {
        let _ = unsafe { DeleteDC(self.0) };
    }
}

struct Bitmap(HBITMAP);
impl Drop for Bitmap {
    fn drop(&mut self) {
        let _ = unsafe { DeleteObject(HGDIOBJ(self.0 .0)) };
    }
}

pub fn capture(area: Rect) -> DeskResult<Pixels> {
    let (width, height) = (area.width(), area.height());
    if area.is_empty() || width > 16384 || height > 16384 {
        return Err(DeskError("capture: size".into()));
    }
    let screen = ScreenDc(unsafe { GetDC(None) });
    if screen.0 .0.is_null() {
        return Err(DeskError("capture: no screen (locked?)".into()));
    }
    let memory = MemoryDc(unsafe { CreateCompatibleDC(Some(screen.0)) });
    let info = BITMAPINFO {
        bmiHeader: BITMAPINFOHEADER {
            biSize: size_of::<BITMAPINFOHEADER>() as u32,
            biWidth: width,
            biHeight: -height, // 음수 = 위에서 아래로
            biPlanes: 1,
            biBitCount: 32,
            biCompression: BI_RGB.0,
            ..Default::default()
        },
        ..Default::default()
    };
    let mut bits: *mut core::ffi::c_void = std::ptr::null_mut();
    let bitmap =
        Bitmap(unsafe { CreateDIBSection(Some(memory.0), &info, DIB_RGB_COLORS, &mut bits, None, 0) }.map_err(os_error("capture"))?);
    if bits.is_null() {
        return Err(DeskError("capture: memory".into()));
    }
    let before = unsafe { SelectObject(memory.0, HGDIOBJ(bitmap.0 .0)) };
    let copied = unsafe {
        BitBlt(memory.0, 0, 0, width, height, Some(screen.0), area.left, area.top, ROP_CODE(SRCCOPY.0 | CAPTUREBLT.0))
    };
    let _ = unsafe { GdiFlush() };
    let result = copied.map_err(os_error("capture: screen (locked?)")).map(|()| {
        let len = width as usize * height as usize * 4;
        // DIB 섹션의 메모리 — `bitmap` 이 살아 있는 동안만 유효하므로 바로 복사한다.
        let data = unsafe { std::slice::from_raw_parts(bits as *const u8, len) }.to_vec();
        Pixels { width: width as u32, height: height as u32, data }
    });
    unsafe { SelectObject(memory.0, before) };
    drop(bitmap);
    result
}

pub fn encode(imaging: &IWICImagingFactory, pixels: &Pixels, width: u32, height: u32) -> DeskResult<Picture> {
    let run = || -> windows::core::Result<Picture> {
        let bitmap = unsafe {
            imaging.CreateBitmapFromMemory(pixels.width, pixels.height, &GUID_WICPixelFormat32bppBGR, pixels.width * 4, &pixels.data)
        }?;
        let scaler = unsafe { imaging.CreateBitmapScaler() }?;
        unsafe { scaler.Initialize(&bitmap, width, height, WICBitmapInterpolationModeHighQualityCubic) }?;
        let converter = unsafe { imaging.CreateFormatConverter() }?;
        unsafe {
            converter.Initialize(&scaler, &GUID_WICPixelFormat24bppBGR, WICBitmapDitherTypeNone, None, 0.0, WICBitmapPaletteTypeCustom)
        }?;
        let source: IWICBitmapSource = windows::core::Interface::cast(&converter)?;
        let png = write(imaging, &GUID_ContainerFormatPng, &source, width, height)?;
        if png.len() <= PNG_LIMIT {
            return Ok(Picture { bytes: png, mime: "image/png", width, height });
        }
        let jpeg = write(imaging, &GUID_ContainerFormatJpeg, &source, width, height)?;
        Ok(if jpeg.len() < png.len() {
            Picture { bytes: jpeg, mime: "image/jpeg", width, height }
        } else {
            Picture { bytes: png, mime: "image/png", width, height }
        })
    };
    run().map_err(os_error("picture"))
}

fn write(imaging: &IWICImagingFactory, format: &GUID, source: &IWICBitmapSource, width: u32, height: u32) -> windows::core::Result<Vec<u8>> {
    let stream = unsafe { CreateStreamOnHGlobal(HGLOBAL::default(), true) }?;
    let encoder = unsafe { imaging.CreateEncoder(format, std::ptr::null()) }?;
    unsafe { encoder.Initialize(&stream, WICBitmapEncoderNoCache) }?;
    let mut frame = None;
    let mut options = None;
    unsafe { encoder.CreateNewFrame(&mut frame, &mut options) }?;
    let frame = frame.ok_or_else(windows::core::Error::empty)?;
    let mut pixel_format = GUID_WICPixelFormat24bppBGR;
    unsafe {
        frame.Initialize(options.as_ref())?;
        frame.SetSize(width, height)?;
        frame.SetPixelFormat(&mut pixel_format)?;
        frame.WriteSource(source, std::ptr::null())?;
        frame.Commit()?;
        encoder.Commit()?;
    }
    let mut stat = STATSTG::default();
    unsafe { stream.Stat(&mut stat, STATFLAG_NONAME) }?;
    unsafe { stream.Seek(0, STREAM_SEEK_SET, None) }?;
    let mut out = vec![0u8; stat.cbSize as usize];
    let mut filled = 0usize;
    while filled < out.len() {
        let mut got = 0u32;
        unsafe { stream.Read(out[filled..].as_mut_ptr().cast(), (out.len() - filled) as u32, Some(&mut got)) }.ok()?;
        if got == 0 {
            break;
        }
        filled += got as usize;
    }
    out.truncate(filled);
    Ok(out)
}
