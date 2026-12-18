import { formatAmounts, formatMoney, formatPercent, parseInsightDetail } from '../src/lib/insightDetails';

describe('proactive insight details', () => {
  it('parses valid detail and degrades invalid JSON', () => {
    expect(parseInsightDetail('{"unknownCount":2,"projections":[]}')).toEqual({
      unknownCount: 2,
      projections: [],
    });
    expect(parseInsightDetail('{bad json')).toEqual({});
    expect(parseInsightDetail(null)).toEqual({});
    expect(parseInsightDetail('[]')).toEqual({});
  });

  it('formats multi-currency totals and projection values', () => {
    expect(formatAmounts({ EUR: 12.5, USD: 8 })).toBe('12.50 EUR, 8.00 USD');
    expect(formatAmounts({})).toBe('—');
    expect(formatMoney(120, 'EUR')).toBe('120.00 EUR');
    expect(formatMoney(undefined, 'EUR')).toBe('—');
    expect(formatPercent(20)).toBe('+20.00%');
    expect(formatPercent(-2.5)).toBe('-2.50%');
  });
});
