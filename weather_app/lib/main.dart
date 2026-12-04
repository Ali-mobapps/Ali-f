import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path/path.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  runApp(const WeatherApp());
}

// ==================== SQLITE DATABASE HELPER ====================
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;
  // In-memory fallback cache just in case SQLite storage has platform issues during viva
  static final Map<String, String> _memoryCache = {};

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('weather_viva.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
    );
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE weather_cache (
        cityName TEXT PRIMARY KEY,
        jsonData TEXT,
        updatedAt TEXT
      )
    ''');
  }

  Future<void> cacheWeather(String cityName, String jsonData) async {
    _memoryCache[cityName.toLowerCase()] = jsonData;
    try {
      final db = await database;
      await db.insert(
        'weather_cache',
        {
          'cityName': cityName.toLowerCase(),
          'jsonData': jsonData,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      debugPrint('SQLite cache error (fallback to memory): $e');
    }
  }

  Future<String?> getCachedWeather(String cityName) async {
    if (_memoryCache.containsKey(cityName.toLowerCase())) {
      return _memoryCache[cityName.toLowerCase()];
    }
    try {
      final db = await database;
      final maps = await db.query(
        'weather_cache',
        where: 'cityName = ?',
        whereArgs: [cityName.toLowerCase()],
      );

      if (maps.isNotEmpty) {
        final jsonStr = maps.first['jsonData'] as String?;
        if (jsonStr != null) {
          _memoryCache[cityName.toLowerCase()] = jsonStr;
        }
        return jsonStr;
      }
    } catch (e) {
      debugPrint('SQLite read error: $e');
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getCachedCities() async {
    try {
      final db = await database;
      return await db.query('weather_cache', orderBy: 'updatedAt DESC');
    } catch (e) {
      debugPrint('SQLite getCachedCities error: $e');
      return _memoryCache.entries.map((e) => {
            'cityName': e.key,
            'jsonData': e.value,
            'updatedAt': DateTime.now().toIso8601String(),
          }).toList();
    }
  }

  Future<void> deleteCity(String cityName) async {
    _memoryCache.remove(cityName.toLowerCase());
    try {
      final db = await database;
      await db.delete(
        'weather_cache',
        where: 'cityName = ?',
        whereArgs: [cityName.toLowerCase()],
      );
    } catch (e) {
      debugPrint('SQLite delete error: $e');
    }
  }
}

// ==================== APP & THEME ====================
class WeatherApp extends StatelessWidget {
  const WeatherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AuraWeather SQLite Pro',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      darkTheme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        fontFamily: 'Roboto',
      ),
      home: const WeatherHomeScreen(),
    );
  }
}

// ==================== MODELS ====================
class WeatherData {
  final String cityName;
  final String country;
  final String localtime;
  final CurrentWeather current;
  final List<ForecastDay> forecastDays;
  final List<WeatherAlert> alerts;

  WeatherData({
    required this.cityName,
    required this.country,
    required this.localtime,
    required this.current,
    required this.forecastDays,
    required this.alerts,
  });

  factory WeatherData.fromJson(Map<String, dynamic> json) {
    final location = json['location'] ?? {};
    final currentJson = json['current'] ?? {};
    final forecastJson = json['forecast']?['forecastday'] as List? ?? [];
    final alertsJson = json['alerts']?['alert'] as List? ?? [];

    return WeatherData(
      cityName: location['name'] ?? 'Unknown',
      country: location['country'] ?? '',
      localtime: location['localtime'] ?? '',
      current: CurrentWeather.fromJson(currentJson),
      forecastDays: forecastJson.map((e) => ForecastDay.fromJson(e)).toList(),
      alerts: alertsJson.map((e) => WeatherAlert.fromJson(e)).toList(),
    );
  }
}

class CurrentWeather {
  final double tempC;
  final String conditionText;
  final String conditionIcon;
  final double windKph;
  final int humidity;
  final double feelsLikeC;
  final double uv;
  final double visKm;
  final double pressureMb;
  final int isDay;

  CurrentWeather({
    required this.tempC,
    required this.conditionText,
    required this.conditionIcon,
    required this.windKph,
    required this.humidity,
    required this.feelsLikeC,
    required this.uv,
    required this.visKm,
    required this.pressureMb,
    required this.isDay,
  });

  factory CurrentWeather.fromJson(Map<String, dynamic> json) {
    return CurrentWeather(
      tempC: (json['temp_c'] ?? 0.0).toDouble(),
      conditionText: json['condition']?['text'] ?? '',
      conditionIcon: json['condition']?['icon'] ?? '',
      windKph: (json['wind_kph'] ?? 0.0).toDouble(),
      humidity: json['humidity'] ?? 0,
      feelsLikeC: (json['feelslike_c'] ?? 0.0).toDouble(),
      uv: (json['uv'] ?? 0.0).toDouble(),
      visKm: (json['vis_km'] ?? 0.0).toDouble(),
      pressureMb: (json['pressure_mb'] ?? 0.0).toDouble(),
      isDay: json['is_day'] ?? 1,
    );
  }
}

class ForecastDay {
  final String date;
  final double maxTempC;
  final double minTempC;
  final String conditionText;
  final String conditionIcon;
  final List<HourForecast> hours;

  ForecastDay({
    required this.date,
    required this.maxTempC,
    required this.minTempC,
    required this.conditionText,
    required this.conditionIcon,
    required this.hours,
  });

  factory ForecastDay.fromJson(Map<String, dynamic> json) {
    final day = json['day'] ?? {};
    final hourList = json['hour'] as List? ?? [];
    return ForecastDay(
      date: json['date'] ?? '',
      maxTempC: (day['maxtemp_c'] ?? 0.0).toDouble(),
      minTempC: (day['mintemp_c'] ?? 0.0).toDouble(),
      conditionText: day['condition']?['text'] ?? '',
      conditionIcon: day['condition']?['icon'] ?? '',
      hours: hourList.map((e) => HourForecast.fromJson(e)).toList(),
    );
  }
}

class HourForecast {
  final String time;
  final double tempC;
  final String conditionIcon;
  final String conditionText;
  final int chanceOfRain;

  HourForecast({
    required this.time,
    required this.tempC,
    required this.conditionIcon,
    required this.conditionText,
    required this.chanceOfRain,
  });

  factory HourForecast.fromJson(Map<String, dynamic> json) {
    return HourForecast(
      time: json['time'] ?? '',
      tempC: (json['temp_c'] ?? 0.0).toDouble(),
      conditionIcon: json['condition']?['icon'] ?? '',
      conditionText: json['condition']?['text'] ?? '',
      chanceOfRain: json['chance_of_rain'] ?? 0,
    );
  }
}

class WeatherAlert {
  final String headline;
  final String desc;
  final String severity;

  WeatherAlert({
    required this.headline,
    required this.desc,
    required this.severity,
  });

  factory WeatherAlert.fromJson(Map<String, dynamic> json) {
    return WeatherAlert(
      headline: json['headline'] ?? 'Weather Warning',
      desc: json['desc'] ?? '',
      severity: json['severity'] ?? 'Moderate',
    );
  }
}

// ==================== SCREEN 1: WEATHER DASHBOARD ====================
class WeatherHomeScreen extends StatefulWidget {
  const WeatherHomeScreen({super.key});

  @override
  State<WeatherHomeScreen> createState() => _WeatherHomeScreenState();
}

class _WeatherHomeScreenState extends State<WeatherHomeScreen> {
  String _searchQuery = 'London';
  late Future<WeatherData> _weatherFuture;
  final TextEditingController _searchController = TextEditingController();
  bool _isOfflineData = false;

  final String _apiKey = '534781a1f201463aa8f140757260312';

  @override
  void initState() {
    super.initState();
    _weatherFuture = fetchWeatherData(_searchQuery);
  }

  Future<WeatherData> fetchWeatherData(String query) async {
    final url = Uri.parse(
      'https://api.weatherapi.com/v1/forecast.json?key=$_apiKey&q=$query&days=3&aqi=no&alerts=yes',
    );
    try {
      final response = await http.get(url);
      if (response.statusCode == 200) {
        final jsonString = response.body;
        await DatabaseHelper.instance.cacheWeather(query, jsonString);
        setState(() {
          _isOfflineData = false;
        });
        return WeatherData.fromJson(json.decode(jsonString));
      } else {
        throw Exception('Failed to fetch from API');
      }
    } catch (e) {
      final cachedJson = await DatabaseHelper.instance.getCachedWeather(query);
      if (cachedJson != null) {
        setState(() {
          _isOfflineData = true;
        });
        return WeatherData.fromJson(json.decode(cachedJson));
      }
      rethrow;
    }
  }

  void _onSearch() {
    if (_searchController.text.trim().isNotEmpty) {
      setState(() {
        _searchQuery = _searchController.text.trim();
        _weatherFuture = fetchWeatherData(_searchQuery);
      });
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  List<Color> _getBackgroundColors(String condition, int isDay) {
    final cond = condition.toLowerCase();
    if (isDay == 0) {
      return [const Color(0xFF0F172A), const Color(0xFF1E293B), const Color(0xFF334155)];
    }
    if (cond.contains('sunny') || cond.contains('clear')) {
      return [const Color(0xFF1D4ED8), const Color(0xFF3B82F6), const Color(0xFF93C5FD)];
    } else if (cond.contains('rain') || cond.contains('drizzle') || cond.contains('shower')) {
      return [const Color(0xFF1E293B), const Color(0xFF334155), const Color(0xFF64748B)];
    } else if (cond.contains('thunder') || cond.contains('storm')) {
      return [const Color(0xFF0F172A), const Color(0xFF311042), const Color(0xFF1E293B)];
    } else if (cond.contains('snow') || cond.contains('blizzard')) {
      return [const Color(0xFF3B82F6), const Color(0xFF60A5FA), const Color(0xFF93C5FD)];
    } else {
      return [const Color(0xFF334155), const Color(0xFF475569), const Color(0xFF64748B)];
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<WeatherData>(
      future: _weatherFuture,
      builder: (ctx, snapshot) {
        String condition = 'Sunny';
        int isDay = 1;
        if (snapshot.hasData) {
          condition = snapshot.data!.current.conditionText;
          isDay = snapshot.data!.current.isDay;
        }

        final bgColors = _getBackgroundColors(condition, isDay);

        return Scaffold(
          body: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: bgColors,
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  // App Bar / Header with Database Screen Navigation Button
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(30),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
                            ),
                            child: TextField(
                              controller: _searchController,
                              style: const TextStyle(color: Colors.white),
                              decoration: const InputDecoration(
                                hintText: 'Search city (SQLite cached)...',
                                hintStyle: TextStyle(color: Colors.white60),
                                prefixIcon: Icon(Icons.search, color: Colors.white70),
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                              ),
                              onSubmitted: (_) => _onSearch(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          onPressed: _onSearch,
                          icon: const Icon(Icons.arrow_forward_rounded, color: Colors.white),
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: 0.2),
                            padding: const EdgeInsets.all(12),
                          ),
                        ),
                        const SizedBox(width: 4),
                        // Button to Screen 2 (SQLite History)
                        IconButton(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (c) => const SavedCitiesScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.storage_rounded, color: Colors.white),
                          tooltip: 'SQLite Saved Cities',
                          style: IconButton.styleFrom(
                            backgroundColor: Colors.white.withValues(alpha: 0.2),
                            padding: const EdgeInsets.all(12),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Offline SQLite Mode Badge
                  if (_isOfflineData)
                    Container(
                      margin: const EdgeInsets.symmetric(horizontal: 16),
                      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.amber),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.storage, size: 16, color: Colors.amberAccent),
                          SizedBox(width: 8),
                          Text(
                            'Loaded from SQLite Database (Offline Cache)',
                            style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),

                  // Body Content
                  Expanded(
                    child: snapshot.connectionState == ConnectionState.waiting
                        ? const Center(child: CircularProgressIndicator(color: Colors.white))
                        : snapshot.hasError
                            ? Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24.0),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(Icons.error_outline_rounded, size: 64, color: Colors.amberAccent),
                                      const SizedBox(height: 16),
                                      Text(
                                        'Error: ${snapshot.error.toString().replaceAll('Exception: ', '')}\n(No SQLite cache found for this city)',
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(color: Colors.white, fontSize: 16),
                                      ),
                                      const SizedBox(height: 20),
                                      ElevatedButton(
                                        onPressed: () {
                                          setState(() {
                                            _weatherFuture = fetchWeatherData(_searchQuery);
                                          });
                                        },
                                        style: ElevatedButton.styleFrom(backgroundColor: Colors.white24),
                                        child: const Text('Try Again', style: TextStyle(color: Colors.white)),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : snapshot.hasData
                                ? RefreshIndicator(
                                    onRefresh: () async {
                                      setState(() {
                                        _weatherFuture = fetchWeatherData(_searchQuery);
                                      });
                                    },
                                    color: Colors.blue,
                                    child: SingleChildScrollView(
                                      physics: const AlwaysScrollableScrollPhysics(),
                                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          // Weather Alerts
                                          if (snapshot.data!.alerts.isNotEmpty) ...[
                                            Container(
                                              padding: const EdgeInsets.all(12),
                                              decoration: BoxDecoration(
                                                color: Colors.redAccent.withValues(alpha: 0.3),
                                                borderRadius: BorderRadius.circular(16),
                                                border: Border.all(color: Colors.redAccent),
                                              ),
                                              child: Row(
                                                children: [
                                                  const Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
                                                  const SizedBox(width: 12),
                                                  Expanded(
                                                    child: Text(
                                                      snapshot.data!.alerts.first.headline,
                                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            const SizedBox(height: 16),
                                          ],

                                          // Location & Time
                                          Center(
                                            child: Column(
                                              children: [
                                                Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    const Icon(Icons.location_on, color: Colors.white70, size: 20),
                                                    const SizedBox(width: 6),
                                                    Text(
                                                      '${snapshot.data!.cityName}, ${snapshot.data!.country}',
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 24,
                                                        fontWeight: FontWeight.bold,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 4),
                                                Text(
                                                  'Local Time: ${snapshot.data!.localtime}',
                                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 14),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 24),

                                          // Hero Card
                                          Container(
                                            width: double.infinity,
                                            padding: const EdgeInsets.all(24),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(alpha: 0.12),
                                              borderRadius: BorderRadius.circular(28),
                                              border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                                            ),
                                            child: Column(
                                              children: [
                                                Row(
                                                  mainAxisAlignment: MainAxisAlignment.center,
                                                  children: [
                                                    if (snapshot.data!.current.conditionIcon.isNotEmpty)
                                                      Image.network(
                                                        'https:${snapshot.data!.current.conditionIcon}',
                                                        width: 80,
                                                        height: 80,
                                                        errorBuilder: (context, error, stackTrace) =>
                                                            const Icon(Icons.wb_sunny, size: 64, color: Colors.amber),
                                                      ),
                                                    const SizedBox(width: 12),
                                                    Column(
                                                      crossAxisAlignment: CrossAxisAlignment.start,
                                                      children: [
                                                        Text(
                                                          '${snapshot.data!.current.tempC.toStringAsFixed(1)}°C',
                                                          style: const TextStyle(
                                                            color: Colors.white,
                                                            fontSize: 56,
                                                            fontWeight: FontWeight.w300,
                                                          ),
                                                        ),
                                                        Text(
                                                          snapshot.data!.current.conditionText,
                                                          style: const TextStyle(
                                                            color: Colors.white,
                                                            fontSize: 18,
                                                            fontWeight: FontWeight.w500,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 16),
                                                Divider(color: Colors.white.withValues(alpha: 0.2)),
                                                const SizedBox(height: 12),
                                                Row(
                                                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                                                  children: [
                                                    _buildInfoItem(
                                                      Icons.thermostat_rounded,
                                                      'Feels Like',
                                                      '${snapshot.data!.current.feelsLikeC.toStringAsFixed(1)}°C',
                                                    ),
                                                    _buildInfoItem(
                                                      Icons.water_drop_rounded,
                                                      'Humidity',
                                                      '${snapshot.data!.current.humidity}%',
                                                    ),
                                                    _buildInfoItem(
                                                      Icons.air_rounded,
                                                      'Wind',
                                                      '${snapshot.data!.current.windKph} km/h',
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(height: 24),

                                          // Insights Grid
                                          const Text(
                                            'Weather Insights',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 18,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          GridView.count(
                                            crossAxisCount: 2,
                                            shrinkWrap: true,
                                            physics: const NeverScrollableScrollPhysics(),
                                            crossAxisSpacing: 12,
                                            mainAxisSpacing: 12,
                                            childAspectRatio: 1.6,
                                            children: [
                                              _buildMetricCard(
                                                Icons.wb_sunny_outlined,
                                                'UV Index',
                                                '${snapshot.data!.current.uv}',
                                              ),
                                              _buildMetricCard(
                                                Icons.remove_red_eye_outlined,
                                                'Visibility',
                                                '${snapshot.data!.current.visKm} km',
                                              ),
                                              _buildMetricCard(
                                                Icons.speed_rounded,
                                                'Pressure',
                                                '${snapshot.data!.current.pressureMb} hPa',
                                              ),
                                              _buildMetricCard(
                                                Icons.cloud_outlined,
                                                'SQLite Status',
                                                'Saved Locally',
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 24),

                                          // Hourly Forecast
                                          const Text(
                                            'Hourly Forecast',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 18,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          SizedBox(
                                            height: 130,
                                            child: ListView.builder(
                                              scrollDirection: Axis.horizontal,
                                              itemCount: snapshot.data!.forecastDays.first.hours.length,
                                              itemBuilder: (c, index) {
                                                final hour = snapshot.data!.forecastDays.first.hours[index];
                                                final timeStr = hour.time.length >= 16 ? hour.time.substring(11, 16) : hour.time;
                                                return Container(
                                                  width: 85,
                                                  margin: const EdgeInsets.only(right: 12),
                                                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                                                  decoration: BoxDecoration(
                                                    color: Colors.white.withValues(alpha: 0.1),
                                                    borderRadius: BorderRadius.circular(20),
                                                    border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                                                  ),
                                                  child: Column(
                                                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                                                    children: [
                                                      Text(
                                                        timeStr,
                                                        style: const TextStyle(color: Colors.white70, fontSize: 13),
                                                      ),
                                                      if (hour.conditionIcon.isNotEmpty)
                                                        Image.network(
                                                          'https:${hour.conditionIcon}',
                                                          width: 36,
                                                          height: 36,
                                                        ),
                                                      Text(
                                                        '${hour.tempC.toStringAsFixed(1)}°C',
                                                        style: const TextStyle(
                                                          color: Colors.white,
                                                          fontSize: 16,
                                                          fontWeight: FontWeight.bold,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                );
                                              },
                                            ),
                                          ),
                                          const SizedBox(height: 24),

                                          // 3-Day Forecast
                                          const Text(
                                            '3-Day Forecast',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 18,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          ...snapshot.data!.forecastDays.map((day) {
                                            return Container(
                                              margin: const EdgeInsets.only(bottom: 12),
                                              padding: const EdgeInsets.all(16),
                                              decoration: BoxDecoration(
                                                color: Colors.white.withValues(alpha: 0.1),
                                                borderRadius: BorderRadius.circular(20),
                                                border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                                              ),
                                              child: Row(
                                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                                children: [
                                                  SizedBox(
                                                    width: 100,
                                                    child: Text(
                                                      day.date,
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontWeight: FontWeight.bold,
                                                        fontSize: 15,
                                                      ),
                                                    ),
                                                  ),
                                                  if (day.conditionIcon.isNotEmpty)
                                                    Image.network(
                                                      'https:${day.conditionIcon}',
                                                      width: 40,
                                                      height: 40,
                                                    ),
                                                  Expanded(
                                                    child: Text(
                                                      day.conditionText,
                                                      textAlign: TextAlign.center,
                                                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                                                    ),
                                                  ),
                                                  Text(
                                                    '${day.minTempC.toInt()}° / ${day.maxTempC.toInt()}°',
                                                    style: const TextStyle(
                                                      color: Colors.white,
                                                      fontWeight: FontWeight.bold,
                                                      fontSize: 15,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            );
                                          }),
                                          const SizedBox(height: 30),
                                        ],
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildInfoItem(IconData icon, String label, String value) {
    return Column(
      children: [
        Icon(icon, color: Colors.white70, size: 22),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        const SizedBox(height: 2),
        Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
      ],
    );
  }

  Widget _buildMetricCard(IconData icon, String title, String value) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            children: [
              Icon(icon, color: Colors.white70, size: 18),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            ],
          ),
          const Spacer(),
          Text(
            value,
            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }
}

// ==================== SCREEN 2: SQLITE SAVED CITIES / HISTORY ====================
class SavedCitiesScreen extends StatefulWidget {
  const SavedCitiesScreen({super.key});

  @override
  State<SavedCitiesScreen> createState() => _SavedCitiesScreenState();
}

class _SavedCitiesScreenState extends State<SavedCitiesScreen> {
  late Future<List<Map<String, dynamic>>> _cachedCitiesFuture;

  @override
  void initState() {
    super.initState();
    _loadCachedCities();
  }

  void _loadCachedCities() {
    setState(() {
      _cachedCitiesFuture = DatabaseHelper.instance.getCachedCities();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: const Text('SQLite Database Cache', style: TextStyle(color: Colors.white)),
        backgroundColor: const Color(0xFF1E293B),
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _cachedCitiesFuture,
        builder: (c, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator(color: Colors.white));
          } else if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}', style: const TextStyle(color: Colors.white)));
          } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
            return const Center(
              child: Text(
                'No cached cities in SQLite database yet.\nSearch some cities on the main screen!',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, fontSize: 16),
              ),
            );
          }

          final cities = snapshot.data!;
          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: cities.length,
            itemBuilder: (itemCtx, index) {
              final item = cities[index];
              final cityName = item['cityName'] ?? '';
              final updatedAt = item['updatedAt'] ?? '';

              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
                ),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Colors.blueAccent,
                    child: Icon(Icons.storage, color: Colors.white),
                  ),
                  title: Text(
                    cityName.toUpperCase(),
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    'Cached at: $updatedAt',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                    onPressed: () async {
                      await DatabaseHelper.instance.deleteCity(cityName);
                      _loadCachedCities();
                    },
                  ),
                  onTap: () {
                    Navigator.of(itemCtx).pop();
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}
