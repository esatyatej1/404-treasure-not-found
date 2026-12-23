import 'dart:async';

import 'package:flutter/material.dart';

import 'api.dart';
import 'final_call.dart';
import 'pause.dart';
import 'rival_banner_view.dart';
import 'rival_news.dart';
import 'rival_sound.dart';
import 'rival_tracker.dart';
import 'sabotage_layer.dart';

/// Wraps the whole app (MaterialApp.builder). While a team is logged in it asks
/// every 2 s who finished a round, and drops a banner over whatever screen the
/// team is on. Never on the TV, and it waits while the game is paused.
/// The final call's countdown comes with the same news and sits above the page.
class RivalLayer extends StatefulWidget {
  const RivalLayer({super.key, required this.child, this.fetch});
  final Widget child;
  final Future<RivalNews> Function()? fetch; // for tests

  @override
  State<RivalLayer> createState() => _RivalLayerState();
}

class _RivalLayerState extends State<RivalLayer> {
  static const _maxQueue = 5; // older news is dropped

  late final Future<RivalNews> Function() _fetch = widget.fetch ?? HuntApi().rivals;
  final _tracker = RivalTracker();
  final _queue = <RivalBanner>[];
  RivalBanner? _now;
  FinalCall? _call;
  String _myCode = '';
  Timer? _poll;
  String? _token;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _load());
    HuntPause.state.addListener(_next);
  }

  @override
  void dispose() {
    _poll?.cancel();
    HuntPause.state.removeListener(_next);
    super.dispose();
  }

  void _forget() {
    _tracker.reset();
    _queue.clear();
    if (_now != null || _call != null) {
      setState(() {
        _now = null;
        _call = null;
      });
    }
  }

  Future<void> _load() async {
    final token = HuntApi.token;
    if (token != _token) {
      _token = token;
      _forget();
    }
    if (SabotageLayer.suspended.value) return _forget();
    if (token == null || _busy) return;
    _busy = true;
    try {
      final news = await _fetch();
      if (!mounted || token != HuntApi.token || SabotageLayer.suspended.value) return;
      if (_call != null || news.finalCall != null) {
        setState(() {
          _call = news.finalCall;
          _myCode = news.myCode;
        });
      }
      _queue.addAll(_tracker.take(news));
      if (_queue.length > _maxQueue) _queue.removeRange(0, _queue.length - _maxQueue);
      _next();
    } catch (_) {
      // offline or an older server: no banners
    } finally {
      _busy = false;
    }
  }

  void _next() {
    if (!mounted || _now != null || _queue.isEmpty || HuntPause.paused) return;
    setState(() => _now = _queue.removeAt(0));
    if (!_now!.quiet) RivalSound.play(_now!.tone);
  }

  @override
  Widget build(BuildContext context) => Stack(textDirection: TextDirection.ltr, children: [
        Positioned.fill(
          child: Column(children: [
            if (_call case final c?)
              SafeArea(
                bottom: false,
                child: FinalCallBar(c, mine: c.code == _myCode, watching: HuntApi.isAdmin),
              ),
            Expanded(key: const ValueKey('page'), child: widget.child),
          ]),
        ),
        if (_now case final b?)
          Positioned.fill(
            child: RivalBannerView(
              key: ObjectKey(b),
              banner: b,
              muted: RivalSound.muted,
              onMute: () => setState(() => RivalSound.muted = !RivalSound.muted),
              onDone: () {
                setState(() => _now = null);
                _next();
              },
            ),
          ),
      ]);
}
