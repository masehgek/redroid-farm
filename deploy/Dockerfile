FROM erstt/redroid:15.0.0_ndk_litegapps_AVD

# BT HAL patched: the rootcanal MAC property key
#   vendor.bt.rootcanal_mac_address -> ro.boot.btmac
# so each container gets a unique Bluetooth MAC from the kernel cmdline
# (androidboot.btmac=XX:XX:XX:XX:XX:XX), with no runtime .sh / setprop.
COPY bt_hal.patched /vendor/bin/hw/android.hardware.bluetooth@1.1-service.sim
RUN chmod 0755 /vendor/bin/hw/android.hardware.bluetooth@1.1-service.sim
