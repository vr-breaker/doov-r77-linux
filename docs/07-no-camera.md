# No-camera variant policy

The target is the **no-camera DOOV R77**. The stock firmware DT still contains
camera plumbing because it is shared with camera-equipped variants:

- I2C2: `camera_main@1a` (OV5693), EEPROM `0x50`, AF `0x0c`, CCU `0x10`
- I2C4: `camera_main_two@2a` (GC5005), EEPROM `0x50`, AF `0x0c`, `camera_sub@2d`
  (SP2509), EEPROM `0x52`, CCU `0x11`
- `kd_camera_hw1`, `camera_af_hw_node`, `flashlights_main`, MIPI CSI/CSI PHY,
  `seninf`, `camsv`, MTK imgsensor/ISP/CCU and their regulators
- Vendor services: `camerahalserver`, `cameraserver`, camera HAL libs and
  `vendor/etc/camera*`, `media_profiles`, camera permissions/overlays

None of this belongs in the no-camera port.

## Kernel/device-tree rules

1. The board DTS must not contain any `camera@*`, `eeprom`, `flashlight`,
   `cci`, `camss`, `seninf`, `mipi_csi2`, `camsv`, `imgsensor` or `ccu` node.
2. Do not enable camera rails: VCAMA, VCAMD, VCAMIO, VLD028, CAM_AVDD,
   CAM_MCLK, CAM_RST/PDN pins stay unclaimed (or are explicitly left off).
3. The config fragment must ensure these are off:

```
# CONFIG_MEDIA_CAMERA_SUPPORT is not set
# CONFIG_VIDEO_DEV is not set
# CONFIG_V4L2_CAMERA is not set
# CONFIG_MTK_IMGSENSOR is not set
# CONFIG_MTK_CAMERA_ISP is not set
# CONFIG_MTK_CAMSV is not set
# CONFIG_MTK_CCU is not set
# CONFIG_MTK_CAM_CAL is not set
# CONFIG_MTK_FLASHLIGHT is not set
# CONFIG_VIDEO_HI846 is not set
# CONFIG_VIDEO_OV5693 is not set
# CONFIG_VIDEO_GC5005 is not set
# CONFIG_VIDEO_SP2509 is not set
```

If `CONFIG_MEDIA_SUPPORT` is needed for something else, keep it but leave the
camera sub-options off. The build script checks the final `.config`.

## Rootfs rules

- Do not install Megapixels, libcamera, `camera` HAL packages, or any camera
  app.
- Do not ship `camerahalserver`/`cameraserver` init services or vendor camera
  `.rc` files.
- Remove camera udev rules and permissions if copied from stock.
- The device package `pmos/device-doov-r77` must not depend on camera packages.
- If a DumberOS/Android rootfs is ever reused, mask the services explicitly:

```
systemctl mask cameraserver camerahalserver 2>/dev/null || true
```

(Android init services are not systemd units; this is only relevant if a
compatibility layer is used.)

## Build-time guard

`scripts/build-kernel.sh` fails if the final config contains any of the
forbidden symbols. This prevents a later config refresh from silently
re-enabling a camera driver.

## Hardware sanity check

On the no-camera variant the camera connectors are unpopulated, so:

- I2C2/I2C4 camera addresses must not ACK; do not add them to the DTS.
- No camera clock (CMMCLK) or rail should be enabled at boot.
- `ls /sys/class/video4linux` should be empty (or absent).
- `dmesg | grep -i camera` should show nothing after the board DTS is clean.

If any of these fails, the port is not no-camera-clean.
