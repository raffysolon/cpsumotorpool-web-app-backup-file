import 'package:cpsumotorpooladmin/pages/services/auth_service.dart';
import 'package:cpsumotorpooladmin/utils/philippine_time.dart';
import 'package:cpsumotorpooladmin/widgets/recorded_trip_route.dart';
import 'package:cpsumotorpooladmin/widgets/app_notification.dart';
import 'package:flutter/material.dart';
import 'package:cpsumotorpooladmin/services/pdf_opener.dart';
import 'package:cpsumotorpooladmin/services/trip_service.dart';
import 'package:cpsumotorpooladmin/widgets/app_shell.dart';
import 'package:cpsumotorpooladmin/widgets/interaction_loading_overlay.dart';
import 'package:cpsumotorpooladmin/widgets/skeleton_widgets_web.dart';

typedef _TravelLeg = ({
  String number,
  String route,
  String scheduled,
  String departure,
  String arrival,
});

// === Trip history page: completed driver trip tickets ===
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  // --- Shared dashboard colors: use the same driver dashboard palette ---
  static const _green = AppColors.primary;
  static const _greenDark = AppColors.primaryDark;
  static const _greenSoft = AppColors.mint;
  static const _ink = AppColors.navy;
  static const _muted = AppColors.mutedDark;
  static const _line = AppColors.border;
  static const _background = AppColors.background;

  static const _dateRanges = ['All time', 'This month', 'Last 3 months'];
  String _selectedDateRange = 'All time';
  bool _isLoading = true;
  bool _isDownloading = false;
  bool _isDialogOpen = false;
  List<_HistoryTrip> _trips = [];
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _loadTrips();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadTrips() async {
    try {
      final result = await TripService.getMyTrips(status: 'completed');
      if (!mounted) return;
      setState(() {
        _trips = result.map(_tripFromApi).toList();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _trips = [];
        _isLoading = false;
      });
    }
  }

  _HistoryTrip _tripFromApi(Map<String, dynamic> data) {
    final route = _route(data);
    final departure = parsePhilippineTimestamp(
      data['scheduled_departure']?.toString(),
    );
    final vehicle = data['vehicle'] is Map ? data['vehicle'] as Map : const {};
    final vehicleName = _text(vehicle['name'] ?? data['vehicle_name']);
    final plate = _text(vehicle['plate_no'] ?? data['plate_no']);
    final movements = [
      for (final movement in _rows(data['movements']))
        (
          number: _text(movement['movement_no']),
          route: _route(movement),
          scheduled: _time(movement['scheduled_departure']),
          departure: _time(movement['actual_departure_at']),
          arrival: _time(movement['actual_arrival_at']),
        ),
    ];
    final outbound = movements.where((leg) => leg.number == '1').firstOrNull;
    final returning = movements.where((leg) => leg.number == '2').firstOrNull;
    final distance = _text(data['total_distance']);
    return _HistoryTrip(
      id: (data['id'] ?? '').toString(),
      route: route,
      date: departure == null ? '—' : _formatDate(departure),
      distance: distance.isEmpty ? '—' : '$distance km',
      duration: '—',
      status: 'Completed',
      vehicle: [
        if (vehicleName.isNotEmpty) vehicleName,
        if (plate.isNotEmpty) plate,
      ].join(' · '),
      purpose: _text(data['purpose']),
      createdBy: switch (data['source']) {
        'admin' => 'Admin',
        'driver' => 'Driver',
        _ => '',
      },
      plannedDeparture: outbound?.scheduled.isNotEmpty == true
          ? outbound!.scheduled
          : _time(data['scheduled_departure']),
      plannedReturn: returning?.scheduled.isNotEmpty == true
          ? returning!.scheduled
          : _time(data['return_scheduled_departure']),
      passengers: [
        for (final passenger in _rows(data['passengers']))
          if (_text(passenger['name']).isNotEmpty)
            [
              _text(passenger['name']),
              if (_text(passenger['designation']).isNotEmpty)
                _text(passenger['designation']),
            ].join(' · '),
      ],
      movements: movements,
    );
  }

  static Iterable<Map> _rows(Object? value) =>
      value is List ? value.whereType<Map>() : const [];

  static String _text(Object? value) => value?.toString().trim() ?? '';

  static String _route(Map data) {
    final origin = _text(data['origin']);
    final destination = _text(data['destination']);
    if (origin.isEmpty && destination.isEmpty) return 'Route not recorded';
    return '${origin.isEmpty ? 'Unknown origin' : origin} to ${destination.isEmpty ? 'Unknown destination' : destination}';
  }

  static String _time(Object? value) {
    final timestamp = _text(value);
    return parsePhilippineTimestamp(timestamp) == null
        ? ''
        : formatPhilippineTimestamp(timestamp) ?? '';
  }

  String _formatDate(DateTime date) =>
      '${_month(date.month)} ${date.day}, ${date.year}';

  String _month(int month) {
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return months[month - 1];
  }

  List<_HistoryTrip> get _filteredTrips {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _trips;

    return _trips.where((trip) {
      final searchableValues = <String>[
        trip.route,
        trip.date,
        trip.distance,
        trip.duration,
        trip.status,
        for (final movement in trip.movements) movement.route,
      ];
      return searchableValues.any(
        (value) => value.toLowerCase().contains(query),
      );
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Scaffold(
          backgroundColor: _background,
          appBar: AppBar(
            backgroundColor: AppColors.glassFill,
            foregroundColor: _ink,
            elevation: 0,
            surfaceTintColor: Colors.transparent,
            title: Text(
              'Trip History (${_trips.length})',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          body: DriverShellAtmosphere(
            child: Column(
              children: [
                _buildDateRangeFilter(),
                _buildSearchBar(),
                Expanded(
                  child: _isLoading && _trips.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(20),
                          child: SkeletonWidgetsWeb.tripList(itemCount: 5),
                        )
                      : _filteredTrips.isEmpty
                      ? _searchQuery.trim().isNotEmpty
                            ? _buildNoSearchResults()
                            : _buildEmptyState()
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
                          itemCount: _filteredTrips.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 14),
                          itemBuilder: (context, index) =>
                              _buildTripCard(_filteredTrips[index]),
                        ),
                ),
              ],
            ),
          ),
        ),
        if (_isDownloading)
          const InteractionLoadingOverlay(
            message: 'Downloading trip ticket...',
          ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        borderRadius: 12,
        child: Row(
          children: [
            const Icon(Icons.search, color: _muted, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _searchQuery = value),
                decoration: const InputDecoration(
                  hintText: 'Search trips...',
                  hintStyle: TextStyle(fontSize: 13, color: _muted),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                style: const TextStyle(fontSize: 14, color: _ink),
              ),
            ),
            if (_searchQuery.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.clear, size: 18),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
                tooltip: 'Clear search',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoSearchResults() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Text(
          'No trips match your search',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted, fontSize: 14),
        ),
      ),
    );
  }

  // --- Date filter: UI is ready for date-range filtering logic ---
  Widget _buildDateRangeFilter() {
    return Container(
      color: Colors.white,
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: Row(
          children: [
            for (final dateRange in _dateRanges) ...[
              ChoiceChip(
                label: Text(dateRange),
                selected: _selectedDateRange == dateRange,
                onSelected: (_) => setState(() {
                  _selectedDateRange = dateRange;
                }),
                selectedColor: _green,
                backgroundColor: Colors.white,
                side: BorderSide(
                  color: _selectedDateRange == dateRange ? _green : _line,
                ),
                labelStyle: TextStyle(
                  color: _selectedDateRange == dateRange
                      ? Colors.white
                      : _greenDark,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
                showCheckmark: false,
              ),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  // --- Completed trip card: route, summary details, and ticket actions ---
  Widget _buildTripCard(_HistoryTrip trip) {
    return GlassCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  trip.route,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _buildCompletedBadge(trip.status),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: _line, height: 1),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final details = [
                _buildTripDetail(
                  'DATE',
                  trip.date,
                  expanded: constraints.maxWidth >= 480,
                ),
                _buildTripDetail(
                  'DISTANCE',
                  trip.distance,
                  expanded: constraints.maxWidth >= 480,
                ),
                _buildTripDetail(
                  'DURATION',
                  trip.duration,
                  expanded: constraints.maxWidth >= 480,
                ),
              ];
              return constraints.maxWidth < 480
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: details,
                    )
                  : Row(children: details);
            },
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              children: [
                TextButton.icon(
                  onPressed: () => _showTripDetails(trip),
                  icon: const Icon(Icons.visibility_outlined, size: 17),
                  label: const Text('View Details'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.black,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
                TextButton.icon(
                  onPressed: () => _downloadPdf(trip.id),
                  icon: const Icon(Icons.download_outlined, size: 17),
                  label: const Text('Download as PDF'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.black,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompletedBadge(String status) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: _greenSoft,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status.toUpperCase(),
        style: const TextStyle(
          color: _greenDark,
          fontSize: 10,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildTripDetail(String label, String value, {bool expanded = true}) {
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: _muted,
            fontSize: 9,
            fontWeight: FontWeight.w700,
            letterSpacing: .6,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          value,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: _greenDark,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
    return expanded ? Expanded(child: detail) : detail;
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.history_rounded, color: _green, size: 48),
          const SizedBox(height: 12),
          const Text(
            'No completed trips yet',
            style: TextStyle(
              color: _ink,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showTripDetails(_HistoryTrip trip) async {
    if (_isDialogOpen) return;
    _isDialogOpen = true;
    try {
      final driver = await AuthService.getName().onError((_, _) => null);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          title: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Trip Details',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    trip.route,
                    style: const TextStyle(
                      color: _ink,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  _buildCompletedBadge(trip.status),
                ],
              ),
            ],
          ),
          content: SizedBox(
            width: 800,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _detailsOverview(trip, _text(driver)),
                  const SizedBox(height: 12),
                  _detailSection('Actual route', [
                    if (int.tryParse(trip.id) case final id?)
                      RecordedTripRoute(
                        tripId: id,
                        loadRoute: TripService.getMyRecordedRoute,
                      )
                    else
                      const Text('No recorded route available.'),
                  ]),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } finally {
      _isDialogOpen = false;
    }
  }

  Widget _detailsOverview(_HistoryTrip trip, String driver) {
    final summary = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _detailSection('Trip information', [
          _detail('Driver', driver),
          _detail('Vehicle', trip.vehicle),
          _detail('Purpose', trip.purpose),
          _detail('Created by', trip.createdBy),
        ]),
        const SizedBox(height: 12),
        _detailSection('Passengers', [
          if (trip.passengers.isEmpty) const Text('None recorded'),
          for (final passenger in trip.passengers)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(passenger),
            ),
        ]),
      ],
    );
    final schedule = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _detailSection('Planned schedule', [
          _detail('Scheduled departure', trip.plannedDeparture),
          _detail('Scheduled return departure', trip.plannedReturn),
        ]),
        const SizedBox(height: 12),
        _detailSection('Actual travel', [
          _detail('Total distance', trip.distance == '—' ? '' : trip.distance),
          if (trip.movements.isEmpty) const Text('No travel times recorded.'),
          for (final leg in trip.movements) ...[
            const Divider(height: 16, color: _line),
            Text(
              switch (leg.number) {
                '1' => 'Outbound',
                '2' => 'Return',
                _ => 'Travel leg',
              },
              style: const TextStyle(fontWeight: FontWeight.w700, color: _ink),
            ),
            Text(leg.route),
            const SizedBox(height: 6),
            _detail('Actual departure', leg.departure),
            _detail('Actual arrival', leg.arrival),
          ],
        ]),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (constraints.maxWidth < 620 * textScale) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [summary, const SizedBox(height: 12), schedule],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: summary),
            const SizedBox(width: 12),
            Expanded(child: schedule),
          ],
        );
      },
    );
  }

  Widget _detailSection(String title, List<Widget> children) => GlassCard(
    padding: const EdgeInsets.all(14),
    borderRadius: 12,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: _greenDark,
          ),
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.mutedDark),
        ),
        Text(
          value.isEmpty ? 'Not recorded' : value,
          style: const TextStyle(color: _ink),
        ),
      ],
    ),
  );

  Future<void> _downloadPdf(String tripId) async {
    if (_isDownloading) return;
    setState(() => _isDownloading = true);
    try {
      final response = await TripService.getTripTicket(int.parse(tripId));
      await downloadPdf(response.bodyBytes, int.parse(tripId));
    } catch (error) {
      if (mounted) {
        AppNotification.show(
          context,
          SnackBar(content: Text('Unable to download PDF: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }
}

class _HistoryTrip {
  const _HistoryTrip({
    required this.id,
    required this.route,
    required this.date,
    required this.distance,
    required this.duration,
    required this.status,
    required this.vehicle,
    required this.purpose,
    required this.createdBy,
    required this.plannedDeparture,
    required this.plannedReturn,
    required this.passengers,
    required this.movements,
  });

  final String id;
  final String route;
  final String date;
  final String distance;
  final String duration;
  final String status;
  final String vehicle;
  final String purpose;
  final String createdBy;
  final String plannedDeparture;
  final String plannedReturn;
  final List<String> passengers;
  final List<_TravelLeg> movements;
}
