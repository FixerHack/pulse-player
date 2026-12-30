/// Що зробити з відео, щоб воно не розходилося зі звуком.
sealed class SyncAction {
  const SyncAction();
}

class SeekVideo extends SyncAction {
  const SeekVideo();
}

class SetVideoRate extends SyncAction {
  const SetVideoRate(this.rate);
  final double rate;
}

/// Невелику різницю непомітно наздоганяємо швидкістю, велику — перемотуванням.
/// [drift] — на скільки відео відстає від звуку (від'ємне — випереджає).
SyncAction syncAction(Duration drift, double speed) {
  final s = drift.inMilliseconds / 1000;
  if (s.abs() > 1.5) return const SeekVideo();
  if (s.abs() < 0.08) return SetVideoRate(speed);
  return SetVideoRate(speed * (1 + (s * 0.4).clamp(-0.25, 0.25)));
}
