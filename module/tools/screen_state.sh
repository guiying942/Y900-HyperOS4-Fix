#!/system/bin/sh
# Lightweight screen-on probe shared by pen helpers (no fork, no dumpsys).
# screen_on returns 0 while the display is on; 1 while the screen is off
# (including folio-closed). Unknown states fall back to "on" so features stay active.
screen_on(){
  _so_v=''
  for _so_f in \
    /sys/class/backlight/panel0-backlight/brightness \
    /sys/class/backlight/panel0-backlight/actual_brightness \
    /sys/class/leds/lcd-backlight/brightness \
    /sys/class/leds/panel0-backlight/brightness \
    /sys/class/backlight/panel1-backlight/brightness; do
    [ -r "$_so_f" ] || continue
    IFS= read -r _so_v < "$_so_f" 2>/dev/null || continue
    case "$_so_v" in
      ''|*[!0-9]*) continue ;;
      0) return 1 ;;
      *) return 0 ;;
    esac
  done
  return 0
}
