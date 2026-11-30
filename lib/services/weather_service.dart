import 'dart:convert';
import 'package:http/http.dart' as http;

class WeatherData {
  final double temperature;
  final int humidity;
  final int weatherCode;
  final double pm25;

  WeatherData({
    required this.temperature,
    required this.humidity,
    required this.weatherCode,
    required this.pm25,
  });

  String get weatherDescription {
    switch (weatherCode) {
      case 0:
        return 'Clear Sky';

      case 1:
        return 'Mainly Clear';

      case 2:
        return 'Partly Cloudy';

      case 3:
        return 'Overcast';

      case 45:
      case 48:
        return 'Foggy';

      case 51:
      case 53:
      case 55:
        return 'Drizzle';

      case 61:
      case 63:
      case 65:
        return 'Rain';

      case 71:
      case 73:
      case 75:
        return 'Snow';

      case 80:
      case 81:
      case 82:
        return 'Rain Showers';

      case 95:
        return 'Thunderstorm';

      case 96:
      case 99:
        return 'Thunderstorm + Hail';

      default:
        return 'Unknown';
    }
  }

  String get airQuality {
    if (pm25 <= 12) {
      return 'Excellent';
    } else if (pm25 <= 35.4) {
      return 'Good';
    } else if (pm25 <= 55.4) {
      return 'Moderate';
    } else if (pm25 <= 150.4) {
      return 'Poor';
    } else {
      return 'Very Poor';
    }
  }
}

class WeatherService {
  Future<WeatherData> getWeather({
    required double latitude,
    required double longitude,
  }) async {
    final weatherUrl = Uri.parse(
      'https://api.open-meteo.com/v1/forecast'
          '?latitude=$latitude'
          '&longitude=$longitude'
          '&current=temperature_2m,relative_humidity_2m,weather_code'
          '&temperature_unit=celsius'
          '&timezone=auto',
    );

    final airQualityUrl = Uri.parse(
      'https://air-quality-api.open-meteo.com/v1/air-quality'
          '?latitude=$latitude'
          '&longitude=$longitude'
          '&current=pm2_5'
          '&timezone=auto',
    );

    final responses = await Future.wait([
      http.get(weatherUrl),
      http.get(airQualityUrl),
    ]);

    final weatherResponse = responses[0];
    final airResponse = responses[1];

    if (weatherResponse.statusCode != 200) {
      throw Exception(
        'Weather API failed: ${weatherResponse.statusCode}',
      );
    }

    if (airResponse.statusCode != 200) {
      throw Exception(
        'Air Quality API failed: ${airResponse.statusCode}',
      );
    }

    final weatherJson =
    jsonDecode(weatherResponse.body) as Map<String, dynamic>;

    final airJson =
    jsonDecode(airResponse.body) as Map<String, dynamic>;

    final currentWeather =
    weatherJson['current'] as Map<String, dynamic>;

    final currentAir =
    airJson['current'] as Map<String, dynamic>;

    return WeatherData(
      temperature:
      (currentWeather['temperature_2m'] as num).toDouble(),

      humidity:
      (currentWeather['relative_humidity_2m'] as num).toInt(),

      weatherCode:
      (currentWeather['weather_code'] as num).toInt(),

      pm25:
      (currentAir['pm2_5'] as num).toDouble(),
    );
  }
}