/// WMO-Wettercodes von Open-Meteo als SF-Symbol und deutscher Text.
public enum WeatherCode {
    public static func describe(_ code: Int, isDay: Bool) -> (symbol: String, text: String) {
        switch code {
        case 0: return (isDay ? "sun.max" : "moon.stars", "Klar")
        case 1: return (isDay ? "sun.max" : "moon.stars", "Überwiegend klar")
        case 2: return (isDay ? "cloud.sun" : "cloud.moon", "Teils bewölkt")
        case 3: return ("cloud", "Bedeckt")
        case 45: return ("cloud.fog", "Nebel")
        case 48: return ("cloud.fog", "Reifnebel")
        case 51, 53, 55: return ("cloud.drizzle", "Nieselregen")
        case 56, 57: return ("cloud.sleet", "Gefrierender Niesel")
        case 61: return ("cloud.rain", "Leichter Regen")
        case 63: return ("cloud.rain", "Regen")
        case 65: return ("cloud.heavyrain", "Starker Regen")
        case 66, 67: return ("cloud.sleet", "Gefrierender Regen")
        case 71: return ("cloud.snow", "Leichter Schneefall")
        case 73: return ("cloud.snow", "Schneefall")
        case 75: return ("cloud.snow", "Starker Schneefall")
        case 77: return ("cloud.snow", "Schneegriesel")
        case 80, 81: return (isDay ? "cloud.sun.rain" : "cloud.moon.rain", "Regenschauer")
        case 82: return ("cloud.heavyrain", "Starke Regenschauer")
        case 85, 86: return ("cloud.snow", "Schneeschauer")
        case 95: return ("cloud.bolt.rain", "Gewitter")
        case 96, 99: return ("cloud.hail", "Gewitter mit Hagel")
        case 97: return ("cloud.bolt.rain", "Schweres Gewitter")
        default: return ("cloud", "Unbekannt")
        }
    }
}
