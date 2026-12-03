import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../l10n/language_provider.dart';

Future<String?> showVoiceSearchSheet(BuildContext context) async {
  final result = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _VoiceSearchSheet(),
  );
  final trimmed = (result ?? '').trim();
  return trimmed.isEmpty ? null : trimmed;
}

class _VoiceSearchSheet extends StatefulWidget {
  const _VoiceSearchSheet();

  @override
  State<_VoiceSearchSheet> createState() => _VoiceSearchSheetState();
}

class _VoiceSearchSheetState extends State<_VoiceSearchSheet>
    with SingleTickerProviderStateMixin {
  final stt.SpeechToText _speech = stt.SpeechToText();
  late final AnimationController _pulseCtrl;

  bool _initializing = true;
  bool _listening = false;
  bool _submitted = false;
  double _soundLevel = 0;
  String _recognizedWords = '';
  String _errorMsg = '';
  late String _activeLocaleId;
  List<stt.LocaleName> _deviceLocales = const [];

  static const List<({String label, String localeId})> _voiceLocales = [
    (label: 'EN (en-IN)', localeId: 'en_IN'),
    (label: 'हिन्दी (hi-IN)', localeId: 'hi_IN'),
    (label: 'मराठी (mr-IN)', localeId: 'mr_IN'),
  ];

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _activeLocaleId = LanguageProvider.instance.speechLocaleId;
    unawaited(_startListeningSession());
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    unawaited(_speech.stop());
    super.dispose();
  }

  String _pickBestSupportedLocale(String desired) {
    if (_deviceLocales.isEmpty) return desired;
    final normDesired = desired.replaceAll('-', '_').toLowerCase();
    for (final loc in _deviceLocales) {
      if (loc.localeId.replaceAll('-', '_').toLowerCase() == normDesired) {
        return loc.localeId;
      }
    }
    final langPrefix = normDesired.split('_').first;
    for (final loc in _deviceLocales) {
      if (loc.localeId.toLowerCase().startsWith('${langPrefix}_') ||
          loc.localeId.toLowerCase() == langPrefix) {
        return loc.localeId;
      }
    }
    for (final fallback in ['hi_IN', 'en_IN', 'en_US']) {
      for (final loc in _deviceLocales) {
        if (loc.localeId.replaceAll('-', '_').toLowerCase() ==
            fallback.toLowerCase()) {
          return loc.localeId;
        }
      }
    }
    return _deviceLocales.first.localeId;
  }

  Future<void> _startListeningSession() async {
    if (mounted) {
      setState(() {
        _initializing = true;
        _errorMsg = '';
      });
    }
    try {
      final available = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if ((status == 'done' || status == 'notListening') && _listening) {
            setState(() => _listening = false);
            if (_recognizedWords.trim().isNotEmpty && !_submitted) {
              _finishWithQuery(_recognizedWords);
            }
          }
        },
        onError: (err) {
          if (!mounted) return;
          setState(() {
            _listening = false;
            _initializing = false;
            _errorMsg = err.errorMsg;
          });
        },
      );

      if (!available) {
        if (!mounted) return;
        final lp = LanguageProvider.instance;
        Navigator.of(context).pop('');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(lp.t('mic_permission_error')),
            action: SnackBarAction(
              label: lp.t('open_settings'),
              textColor: const Color(0xFF34D399),
              onPressed: () {
                Geolocator.openAppSettings();
              },
            ),
          ),
        );
        return;
      }

      try {
        _deviceLocales = await _speech.locales();
      } catch (_) {}

      await _beginListen();
    } catch (_) {
      if (!mounted) return;
      final lp = LanguageProvider.instance;
      Navigator.of(context).pop('');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(lp.t('mic_permission_error')),
          action: SnackBarAction(
            label: lp.t('open_settings'),
            textColor: const Color(0xFF34D399),
            onPressed: () {
              Geolocator.openAppSettings();
            },
          ),
        ),
      );
    }
  }

  Future<void> _beginListen() async {
    final chosenLocale = _pickBestSupportedLocale(_activeLocaleId);
    if (mounted) {
      setState(() {
        _initializing = false;
        _listening = true;
        _errorMsg = '';
      });
    }
    await _speech.listen(
      localeId: chosenLocale,
      listenOptions: stt.SpeechListenOptions(
        partialResults: true,
        cancelOnError: false,
      ),
      onSoundLevelChange: (lvl) {
        if (!mounted) return;
        setState(() => _soundLevel = lvl.clamp(0.0, 12.0));
      },
      onResult: (result) {
        final spoken = result.recognizedWords.trim();
        if (!mounted) return;
        setState(() => _recognizedWords = spoken);
        if (result.finalResult && spoken.isNotEmpty && !_submitted) {
          _finishWithQuery(spoken);
        }
      },
    );
  }

  Future<void> _switchLocale(String localeId) async {
    _activeLocaleId = localeId;
    await _speech.stop();
    await _beginListen();
  }

  void _finishWithQuery(String query) {
    final clean = query.trim();
    if (_submitted || clean.isEmpty || !mounted) return;
    _submitted = true;
    unawaited(_speech.stop());
    Navigator.of(context).pop(clean);
  }

  @override
  Widget build(BuildContext context) {
    final lp = LanguageProvider.instance;
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: EdgeInsets.fromLTRB(
        20,
        14,
        20,
        MediaQuery.of(context).padding.bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 4,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFCBD5E1),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
          Text(
            _initializing
                ? lp.t('listening_starting')
                : lp.t('listening_prompt'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: Color(0xFF0A1E3D),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            lp.t('listening_tap_stop'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 11.5,
              color: Color(0xFF64748B),
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: _voiceLocales.map((v) {
              final active =
                  _activeLocaleId.toLowerCase() == v.localeId.toLowerCase();
              return ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: Text(v.label),
                selected: active,
                selectedColor: const Color(0xFFF7C948),
                backgroundColor: const Color(0xFFF1F5F9),
                labelStyle: TextStyle(
                  fontSize: 11.5,
                  fontWeight: active ? FontWeight.w900 : FontWeight.w700,
                  color: const Color(0xFF0A1E3D),
                ),
                onSelected: (_) => unawaited(_switchLocale(v.localeId)),
              );
            }).toList(),
          ),
          const SizedBox(height: 22),
          AnimatedBuilder(
            animation: _pulseCtrl,
            builder: (_, __) {
              final levelBoost = (_soundLevel / 12.0).clamp(0.0, 1.0) * 0.25;
              final outerScale =
                  1.0 + (_listening ? (_pulseCtrl.value * 0.22 + levelBoost) : 0.0);
              return GestureDetector(
                onTap: () {
                  if (_recognizedWords.trim().isNotEmpty) {
                    _finishWithQuery(_recognizedWords);
                  } else if (_listening) {
                    unawaited(_speech.stop());
                    setState(() => _listening = false);
                  } else {
                    unawaited(_beginListen());
                  }
                },
                child: SizedBox(
                  width: 118,
                  height: 118,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Transform.scale(
                        scale: outerScale,
                        child: Container(
                          width: 96,
                          height: 96,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: (_listening
                                    ? const Color(0xFFDC2626)
                                    : const Color(0xFF0A1E3D))
                                .withValues(alpha: 0.14),
                          ),
                        ),
                      ),
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _listening
                              ? const Color(0xFFDC2626)
                              : const Color(0xFF0A1E3D),
                          boxShadow: [
                            BoxShadow(
                              color: (_listening
                                      ? const Color(0xFFDC2626)
                                      : const Color(0xFF0A1E3D))
                                  .withValues(alpha: 0.28),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Icon(
                          _listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                          color: _listening
                              ? Colors.white
                              : const Color(0xFFF7C948),
                          size: 34,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 16),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Text(
              _recognizedWords.isNotEmpty
                  ? _recognizedWords
                  : (_errorMsg.isNotEmpty
                      ? _errorMsg
                      : 'Amul Milk 1L • Lijjat Papad • Tata Tea...'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight:
                    _recognizedWords.isNotEmpty ? FontWeight.w800 : FontWeight.w500,
                color: _recognizedWords.isNotEmpty
                    ? const Color(0xFF0A1E3D)
                    : const Color(0xFF64748B),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    unawaited(_speech.stop());
                    Navigator.of(context).pop('');
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(lp.t('cancel')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _recognizedWords.trim().isEmpty
                      ? null
                      : () => _finishWithQuery(_recognizedWords),
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF0A1E3D),
                    foregroundColor: const Color(0xFFF7C948),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.search_rounded, size: 18),
                  label: Text(
                    lp.t('search_now'),
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
