import 'dart:async';

import 'package:flutter/material.dart';

import '../services/gps_service.dart';
import '../services/trip_service.dart';
import 'destination_pin_dialog.dart';

class ActiveTripEta extends StatefulWidget {
  const ActiveTripEta({
    super.key,
    required this.vehicleName,
    required this.location,
    required this.onClose,
    this.trackingStatus,
  });

  final String vehicleName;
  final GpsLocation location;
  final VoidCallback onClose;
  final String? trackingStatus;

  @override
  State<ActiveTripEta> createState() => _ActiveTripEtaState();
}

class _ActiveTripEtaState extends State<ActiveTripEta> {
  late final Timer _timer;
  Timer? _gpsExpiryTimer;
  Map<String, dynamic>? _estimate;
  bool _fetching = false;
  bool _failed = false;
  bool _refreshAfterSave = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer.cancel();
    _gpsExpiryTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_fetching) return;
    _fetching = true;
    try {
      final estimate = await TripService.getTripEta(widget.location.trip!.id);
      if (mounted) {
        setState(() {
          _estimate = estimate;
          _failed = false;
        });
        _gpsExpiryTimer?.cancel();
        final recorded = DateTime.tryParse('${estimate['gps_recorded_at']}');
        if (estimate['status'] == 'available' && recorded != null) {
          final remaining = recorded
              .add(const Duration(seconds: 60, milliseconds: 1))
              .difference(DateTime.now());
          if (remaining > Duration.zero) {
            _gpsExpiryTimer = Timer(remaining, () {
              if (mounted) setState(() {});
            });
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _fetching = false;
      if (mounted && _refreshAfterSave) {
        _refreshAfterSave = false;
        await _refresh();
      }
    }
  }

  Future<void> _setPin() async {
    final trip = widget.location.trip!;
    final selected = await showDestinationPinDialog(
      context,
      destination: trip.destination ?? 'Trip #${trip.id}',
      initialPin: null,
      savedDestinations: TripService.getSavedDestinations(),
      save: (point) => TripService.setDestinationPin(
        trip.id,
        point.latitude,
        point.longitude,
      ),
    );
    if (mounted && selected != null) {
      if (_fetching) {
        _refreshAfterSave = true;
        return;
      }
      setState(() {
        _estimate = null;
        _failed = false;
      });
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = widget.location.trip!;
    final status = _estimate?['status'];
    final arrival = DateTime.tryParse('${_estimate?['arrival_at']}');
    final recorded = DateTime.tryParse('${_estimate?['gps_recorded_at']}');
    final speed = _estimate?['speed_kph'] as num?;
    final latest = widget.location.recordedAt;
    final recovered = widget.location.isRecovered;
    final now = DateTime.now();
    final fresh = widget.location.isRecentAt(now);
    final basisId = _estimate?['gps_location_id'];
    final validBasis =
        basisId is int &&
        basisId > 0 &&
        _estimate?['gps_vehicle_id'] == widget.location.vehicleId &&
        _estimate?['gps_upload_source'] == 'live_lte' &&
        widget.location.uploadSource == 'live_lte';
    final sameCapture = recorded?.isAtSameMomentAs(latest) == true;
    final matchesFix = validBasis && basisId == widget.location.id && sameCapture;
    final earlierFix =
        validBasis &&
        basisId != widget.location.id &&
        recorded != null &&
        (recorded.isBefore(latest) || (sameCapture && basisId < widget.location.id));
    final basisAge = recorded == null ? null : now.difference(recorded);
    final basisFresh =
        basisAge != null &&
        basisAge >= const Duration(seconds: -5) &&
        basisAge <= const Duration(seconds: 60);
    final usableFix = matchesFix || earlierFix;
    final showLiveEta =
        !_failed &&
        status == 'available' &&
        usableFix &&
        fresh &&
        basisFresh &&
        arrival != null &&
        arrival.isAfter(now);
    String pht(DateTime time) {
      final local = time.toUtc().add(const Duration(hours: 8));
      return '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(local))} PHT';
    }

    final message = switch (status) {
      'pin_missing' => 'ETA unavailable. Set the destination pin.',
      'return_leg' => 'ETA is available for the outbound leg.',
      'not_driving' =>
        'ETA will appear while the vehicle is on its outbound trip.',
      'routing_unconfigured' =>
        'ETA is unavailable until road routing is configured.',
      'gps_missing' => 'ETA unavailable. Waiting for a GPS reading.',
      'gps_stale' => 'ETA unavailable. The GPS reading is stale.',
      'gps_not_live' => 'ETA unavailable. Waiting for a live GPS reading.',
      'routing_unavailable' => 'No road estimate available right now.',
      'available' when showLiveEta =>
        'Estimated arrival ${pht(arrival)} · ${(arrival.difference(now).inSeconds / 60).ceil()} min left',
      'available' when usableFix && (!fresh || !basisFresh) =>
        'ETA unavailable. The GPS reading is stale.',
      'available' when !usableFix =>
        'Waiting for an ETA from a verified live GPS fix.',
      'available' => 'Waiting for an updated estimate.',
      _ => 'Calculating ETA…',
    };

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 4, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${widget.vehicleName} · Trip #${trip.id}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                IconButton(
                  tooltip: 'Close trip ETA',
                  icon: const Icon(Icons.close),
                  onPressed: widget.onClose,
                ),
              ],
            ),
            if (trip.destination case final destination?) Text(destination),
            Text(_failed ? 'Unable to load the ETA.' : message),
            if (!_failed && status == 'pin_missing')
              TextButton(onPressed: _setPin, child: const Text('Set pin')),
            if (_failed || status == 'routing_unavailable')
              TextButton(onPressed: _refresh, child: const Text('Retry ETA')),
            Text(
              (widget.trackingStatus ??
                      'GPS captured: ${pht(latest)}'
                          '${recovered ? ' · recovered' : (!fresh ? ' · outdated' : '')}') +
                  (showLiveEta && recorded != null
                      ? '\nEstimate based on ${earlierFix ? 'earlier live GPS' : 'GPS'} '
                            'at ${pht(recorded)}'
                            '${speed == null ? '' : ' · ${speed.toStringAsFixed(1)} km/h'}'
                      : ''),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
