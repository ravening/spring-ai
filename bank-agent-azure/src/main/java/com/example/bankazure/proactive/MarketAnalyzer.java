package com.example.bankazure.proactive;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.time.LocalDate;
import java.time.temporal.WeekFields;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

import com.example.bankazure.invest.Instrument;
import com.example.bankazure.invest.InstrumentCatalog;
import org.springframework.stereotype.Component;

/** Weekly market overview: which sectors are growing and where to invest for gains. */
@Component
public class MarketAnalyzer implements Analyzer {

    private final InstrumentCatalog instruments;

    public MarketAnalyzer(InstrumentCatalog instruments) {
        this.instruments = instruments;
    }

    @Override
    public String type() {
        return "MARKET";
    }

    @Override
    public String category() {
        return "market";
    }

    @Override
    public Insight analyze(String userId) {
        List<Map.Entry<String, Double>> sectors = instruments.sectorOverview();
        Map.Entry<String, Double> best = sectors.get(0);
        String suggestedEtf = switch (best.getKey()) {
            case "Germany" -> "EXS1";
            case "USA" -> "SXR8";
            default -> "VWCE";
        };
        Instrument etf = instruments.find(suggestedEtf).orElseThrow();

        StringBuilder body = new StringBuilder("**Market overview (week ");
        LocalDate today = LocalDate.now();
        int week = today.get(WeekFields.of(Locale.ROOT).weekOfYear());
        body.append(today.getYear()).append("-W").append(week).append(")**\n\n");
        body.append("Sector average daily change:\n");
        for (Map.Entry<String, Double> sector : sectors) {
            body.append("- ").append(sector.getKey()).append(": ")
                    .append(String.format(Locale.ROOT, "%+.2f%%", sector.getValue())).append('\n');
        }
        body.append("\n**Growing sector: ").append(best.getKey()).append("** (")
                .append(String.format(Locale.ROOT, "%+.2f%%", best.getValue())).append(" today on average).\n");
        body.append("To participate with broad diversification, consider **").append(etf.symbol())
                .append("** (").append(etf.name()).append(") at ").append(etf.price().toPlainString())
                .append(' ').append(etf.currency()).append(" — a monthly SIP into it keeps the investment steady.\n");

        Map<String, Object> detail = new LinkedHashMap<>();
        detail.put("bestSector", best.getKey());
        detail.put("bestSectorChangePct", BigDecimal.valueOf(best.getValue()).setScale(2, RoundingMode.HALF_UP).toPlainString());
        detail.put("suggestedEtf", suggestedEtf);
        String period = today.getYear() + "-W" + String.format(Locale.ROOT, "%02d", week);
        return new Insight(type(), category(), "Markets: " + best.getKey() + " sector is growing",
                body.toString(), detail, period);
    }
}
