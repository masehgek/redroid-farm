#!/system/bin/sh
setprop persist.sys.timezone Asia/Jakarta
setprop persist.sys.locale id-ID
setprop gsm.sim.msisdn "$(getprop ro.ril.oem.phone_number)"
