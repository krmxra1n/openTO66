/// İzolatlar/süreçler arası kimlik yenileme kilidi (spec §4).
///
/// Arka plan turu ayrı bir Dart izolatında çalışır ve ön plandaki
/// `AuthController`'ın bellek içi tek-uçuş korumasını göremez. Refresh token
/// rotasyonunda iki tarafın aynı anda yenilemesi oturumu düşürebileceğinden
/// her iki taraf da yenilemeden önce bu kilidi alır.
///
/// Neden "dosya oluştur-sil" kilidi (flock değil): POSIX'te `RandomAccessFile.lock`
/// süreç düzeyindedir; WorkManager izolatı uygulamayla AYNI süreçte çalışabilir ve
/// flock iki izolatı birbirinden korumaz. `File.create(exclusive: true)` (O_EXCL)
/// ise hem izolatlar hem süreçler arasında atomiktir.
///
/// GÜVENLİK: Kilit dosyasına yalnızca zaman damgası yazılır; token/VIN yok.
library;

import 'dart:async';
import 'dart:io';

/// Kilit alınamadı (zaman aşımı).
class AuthLockTimeout implements Exception {
  const AuthLockTimeout();

  @override
  String toString() => 'AuthLockTimeout';
}

abstract class AuthLock {
  /// [action]'ı kilit altında çalıştırır; kilit her durumda bırakılır.
  Future<T> synchronized<T>(Future<T> Function() action);
}

/// Kilitsiz (testlerde / kilit gerekmeyen yerlerde).
class NoAuthLock implements AuthLock {
  const NoAuthLock();

  @override
  Future<T> synchronized<T>(Future<T> Function() action) => action();
}

/// Dosya tabanlı kilit: `<dizin>/auth.lock`.
class FileAuthLock implements AuthLock {
  FileAuthLock(
    this._file, {
    this.timeout = const Duration(seconds: 30),
    this.staleAfter = const Duration(seconds: 60),
    this.pollInterval = const Duration(milliseconds: 50),
  });

  /// Dizin yolunu ertelenmiş çözen kurucu (ör. `getApplicationSupportDirectory`).
  factory FileAuthLock.lazy(
    Future<Directory> Function() directory, {
    Duration timeout = const Duration(seconds: 30),
  }) => FileAuthLock._lazy(directory, timeout);

  FileAuthLock._lazy(this._dirResolver, this.timeout)
    : _file = null,
      staleAfter = const Duration(seconds: 60),
      pollInterval = const Duration(milliseconds: 50);

  File? _file;
  Future<Directory> Function()? _dirResolver;

  /// Kilit için bekleme sınırı.
  final Duration timeout;

  /// Bu kadar eski bir kilit dosyası (çöken süreçten kalma) bayat sayılıp kırılır.
  final Duration staleAfter;
  final Duration pollInterval;

  Future<File> _resolve() async {
    final f = _file;
    if (f != null) return f;
    final dir = await _dirResolver!();
    await dir.create(recursive: true);
    return _file = File('${dir.path}${Platform.pathSeparator}auth.lock');
  }

  @override
  Future<T> synchronized<T>(Future<T> Function() action) async {
    final File file;
    try {
      file = await _resolve();
    } on Exception {
      // Dizin çözülemedi (ör. eklenti yok): kilitsiz devam; eski davranış.
      return action();
    }
    final deadline = DateTime.now().add(timeout);
    while (true) {
      try {
        await file.create(exclusive: true);
        await file.writeAsString('${DateTime.now().millisecondsSinceEpoch}');
        break;
      } on FileSystemException {
        // Başkası tutuyor. Bayatsa kır, değilse bekle.
        if (await _isStale(file)) {
          await _release(file);
          continue;
        }
        if (DateTime.now().isAfter(deadline)) throw const AuthLockTimeout();
        await Future<void>.delayed(pollInterval);
      }
    }
    try {
      return await action();
    } finally {
      await _release(file);
    }
  }

  Future<bool> _isStale(File file) async {
    try {
      final age = DateTime.now().difference(await file.lastModified());
      return age > staleAfter;
    } on FileSystemException {
      return false; // az önce bırakıldı; yeniden dene
    }
  }

  Future<void> _release(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // Zaten silinmiş.
    }
  }
}
