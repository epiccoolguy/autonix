# Keeps C: from filling up: at 0 bytes free, Windows detaches WSL's virtual disks and NixOS dies.
# df inside NixOS can't show this, because the virtual disk claims more space than C: has.
export PATH="$PATH:/mnt/c/Windows/System32/WindowsPowerShell/v1.0"
level_file="$RUNTIME_DIRECTORY/level"

notify() {
  powershell.exe -NoProfile -Command - <<PS || echo "could not show the Windows notification"
\$ProgressPreference = 'SilentlyContinue'
\$null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
\$xml = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent('ToastText02')
\$text = \$xml.GetElementsByTagName('text')
\$null = \$text.Item(0).AppendChild(\$xml.CreateTextNode('$1'))
\$null = \$text.Item(1).AppendChild(\$xml.CreateTextNode('$2'))
\$app = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier(\$app).Show([Windows.UI.Notifications.ToastNotification]::new(\$xml))
PS
}

free_gb() {
  echo $(($(df -B1 --output=avail /mnt/c | tail -n 1) / 1024 ** 3))
}

free=$(free_gb)
previous=$(cat "$level_file" 2>/dev/null || echo ok)

if ((free < 50)) && systemctl --quiet is-active docker.service; then
  # Bounded, so a large prune doesn't hold up stopping Docker; the next run continues it.
  timeout 45 docker volume prune --force || echo "volume prune did not finish"
  timeout 45 docker builder prune --force || echo "build cache prune did not finish"
  free=$(free_gb)
fi

if ((free < 20)); then
  level=critical
  outcome="Docker is stopped to keep NixOS running. Free up space, then run: sudo systemctl start docker"
  # The socket too, or the next docker command starts the daemon again.
  systemctl stop docker.socket docker.service || outcome="Docker could not be stopped. Free up space now, or NixOS will crash."
elif ((free < 50)); then
  level=low
  outcome="Cleared unused Docker data. Docker stops below 20 GB."
else
  level=ok
fi
echo "$level" >"$level_file"
[ "$level" != "$previous" ] || exit 0

echo "C: has $free GB free: $previous -> $level"
case "$level" in
  critical) notify "C: is almost full: $free GB free" "$outcome" ;;
  low) notify "C: is filling up: $free GB free" "$outcome" ;;
esac
