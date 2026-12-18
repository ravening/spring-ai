import { BankApiClient, type FetchLike } from '../src/lib/api';

jest.mock('expo-secure-store', () => ({
  getItemAsync: async () => null,
  setItemAsync: async () => undefined,
  deleteItemAsync: async () => undefined,
}));

function makeClient(handler: (url: string, init?: RequestInit) => Response) {
  const calls: { url: string; init?: RequestInit }[] = [];
  const fetchImpl: FetchLike = async (url, init) => {
    calls.push({ url, init });
    return handler(url, init);
  };
  return { client: new BankApiClient('http://test:8095', fetchImpl), calls };
}

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status,
  headers: { 'Content-Type': 'application/json' },
});

describe('proactive / invest / kids / reports API', () => {
  it('fetches insights with optional type filter', async () => {
    const { client, calls } = makeClient(() => json([]));
    await client.getInsights('alice', 'PORTFOLIO', 10);
    expect(calls[0].url).toContain('/api/proactive/insights');
    expect(calls[0].url).toContain('type=PORTFOLIO');
    expect(calls[0].url).toContain('userId=alice');
    await client.getInsights('alice');
    expect(calls[1].url).not.toContain('type=');
  });

  it('reads and updates notification preferences', async () => {
    const { client, calls } = makeClient((_url, init) =>
      json(init?.method === 'PUT' ? { portfolio: false } : { portfolio: true, kids: true }));
    const prefs = await client.getPreferences('alice');
    expect(prefs.portfolio).toBe(true);
    expect(calls[0].url).toContain('/api/proactive/preferences');
    await client.updatePreferences('alice', { portfolio: false });
    expect(calls[1].init?.method).toBe('PUT');
    expect(calls[1].url).toContain('/api/proactive/preferences');
    expect(JSON.parse(String(calls[1].init?.body))).toEqual({ portfolio: false });
  });

  it('reads and updates proactive settings', async () => {
    const { client, calls } = makeClient((_url, init) => json(
      init?.method === 'PUT'
        ? { timezone: 'Europe/Berlin', aiClassificationEnabled: false }
        : { timezone: 'UTC', aiClassificationEnabled: true },
    ));
    await client.getProactiveSettings('alice');
    expect(calls[0].url).toContain('/api/proactive/settings');
    await client.updateProactiveSettings('alice', {
      timezone: 'Europe/Berlin',
      aiClassificationEnabled: false,
    });
    expect(calls[1].init?.method).toBe('PUT');
    expect(JSON.parse(String(calls[1].init?.body))).toEqual({
      timezone: 'Europe/Berlin',
      aiClassificationEnabled: false,
    });
  });

  it('manages investment plans', async () => {
    const { client, calls } = makeClient(() => json({ id: 'p1', status: 'PAUSED' }));
    await client.pauseInvestPlan('p1', 'alice');
    expect(calls[0].url).toBe('http://test:8095/api/invest/plans/p1/pause?userId=alice');
    expect(calls[0].init?.method).toBe('POST');
    await client.cancelInvestPlan('p1', 'alice');
    expect(calls[1].url).toContain('/api/invest/plans/p1/cancel');
    await client.listInvestPlans('alice');
    expect(calls[2].url).toContain('/api/invest/plans');
  });

  it('fetches portfolio and family summary', async () => {
    const { client, calls } = makeClient(() => json([]));
    await client.getPortfolio('alice');
    expect(calls[0].url).toContain('/api/invest/portfolio?');
    await client.getFamilySummary('alice');
    expect(calls[1].url).toContain('/api/invest/portfolio/family');
  });

  it('kids accounts: list, projection, deposit', async () => {
    const { client, calls } = makeClient((url) =>
      json(url.includes('projection') ? [{ year: 1, value: 1200 }] : []));
    await client.listKidsAccounts('alice');
    expect(calls[0].url).toContain('/api/kids/accounts');
    const points = await client.kidsProjection('alice', 'acc-1', 100, 10, 7);
    expect(points[0]).toEqual({ year: 1, value: 1200 });
    expect(calls[1].url).toContain('/api/kids/accounts/acc-1/projection');
    expect(calls[1].url).toContain('monthlyAmount=100');
    await client.depositToKids('alice', 'acc-1', 'checking', 50);
    expect(calls[2].init?.method).toBe('POST');
    expect(calls[2].url).toContain('/api/kids/accounts/acc-1/deposit');
  });

  it('tax reports: generate, list, download url', async () => {
    const { client, calls } = makeClient(() => json({
      id: 'r1', userId: 'alice', filename: 'tax-summary-2025-all.csv', format: 'csv',
      scope: 'all', year: 2025, sizeBytes: 123, createdAt: 1,
    }));
    const row = await client.generateTaxReport('alice', 2025, 'csv', 'all');
    expect(row.filename).toBe('tax-summary-2025-all.csv');
    expect(calls[0].init?.method).toBe('POST');
    expect(calls[0].url).toContain('/api/reports/tax');
    expect(calls[0].url).toContain('format=csv');
    const url = client.reportDownloadUrl('r1', 'alice');
    expect(url).toBe('http://test:8095/api/reports/r1/download?userId=alice');
    await client.listReports('alice');
    expect(calls[1].url).toContain('/api/reports?');
  });
});
