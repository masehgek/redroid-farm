FROM erstt/redroid:15.0.0_ndk_litegapps_AVD@sha256:ba40e6eb5675a207398bd51ae3f0ae9db18f67c11d362ef7a0bddbfb20577629

# 1) De-x86 the build identifiers baked into build.prop (display id, description,
#    flavor, product, and every partition build fingerprint / product model).
#    Real ABI props (ro.product.cpu.abi, abilist, bionic, dalvik isa) stay
#    untouched because the emulator really is x86_64 running ARM translation.
#    Generated from the base image, token `redroid_x86_64`/`redroid15_x86_64`
#    rewritten to `redroid`/`redroid15`, `userdebug`->`user`.
COPY rootfs/ /

# 2) curl + /data/cloudfiles baked into the image (no runtime .sh):
#    - rootfs/system/bin/curl  : static-pie musl curl 8.23.0 (x86_64, OpenSSL)
#    - rootfs/data/cloudfiles/ : image dir; Docker seeds it into a fresh /data
#      named volume on first run, so the path exists with zero scripting.
#    Both come in via the `COPY rootfs/ /` above (exec bit preserved).

# 3) cloudphone-agent baked in; zz-agent.rc starts it at boot
#    (config: /data/cloudfiles/agent.env or androidboot.agent_* props)
COPY agent/cloudphone-agent-amd64 /vendor/cloudphone/cloudphone-agent
COPY agent/libsys_core.so /vendor/cloudphone/libsys_core.so

# 4) BT HAL patched: the rootcanal MAC property key
#    vendor.bt.rootcanal_mac_address -> ro.boot.btmac
#    so each container gets a unique Bluetooth MAC from the kernel cmdline
#    (androidboot.btmac=XX:XX:XX:XX:XX:XX), with no runtime .sh / setprop.
COPY bt_hal.patched /vendor/bin/hw/android.hardware.bluetooth@1.1-service.sim
