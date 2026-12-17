import { useCallback, useState } from 'react';
import {
  Modal, RefreshControl, ScrollView, StyleSheet, Text, TextInput,
  TouchableOpacity, View,
} from 'react-native';
import { useFocusEffect } from 'expo-router';
import { useApp } from '@/state/AppContext';
import { api } from '@/lib/api';
import type { AccountPortfolio, Instrument, JobDto, OrderRow } from '@/lib/types';

function money(value: number | string, currency = ''): string {
  const n = typeof value === 'string' ? Number(value) : value;
  return `${n.toFixed(2)}${currency ? ` ${currency}` : ''}`;
}

/**
 * Investments: instrument catalog, portfolio per account (own + kids), active SIP
 * plans with pause/resume/cancel, and a "start SIP" sheet.
 */
export default function InvestScreen() {
  const { userId, showToast } = useApp();
  const [instruments, setInstruments] = useState<Instrument[]>([]);
  const [portfolios, setPortfolios] = useState<AccountPortfolio[]>([]);
  const [plans, setPlans] = useState<JobDto[]>([]);
  const [orders, setOrders] = useState<OrderRow[]>([]);
  const [sheet, setSheet] = useState<null | { symbol: string }>(null);
  const [amount, setAmount] = useState('200');
  const [day, setDay] = useState('1');

  const load = useCallback(async () => {
    if (!userId) return;
    try {
      const [inst, pf, pl, ord] = await Promise.all([
        api.listInstruments(userId),
        api.getPortfolio(userId),
        api.listInvestPlans(userId),
        api.listOrders(userId, 20),
      ]);
      setInstruments(inst);
      setPortfolios(pf);
      setPlans(pl);
      setOrders(ord);
    } catch {
      showToast('Could not load investments');
    }
  }, [userId, showToast]);

  useFocusEffect(useCallback(() => { void load(); }, [load]));

  const createPlan = useCallback(async () => {
    if (!userId || !sheet) return;
    try {
      const accounts = await api.listAccounts(userId);
      const checking = accounts.find((a) => a.type === 'CHECKING') ?? accounts[0];
      const dayNum = Math.min(28, Math.max(1, Number(day) || 1));
      const payload = {
        symbol: sheet.symbol,
        amount,
        fromAccountId: checking?.accountId,
        dayOfMonth: dayNum,
      };
      await api.createJob(userId, {
        type: 'invest',
        payload: JSON.stringify(payload),
        cron: `0 0 9 ${dayNum} * *`,
      });
      showToast(`SIP created: ${amount}/month in ${sheet.symbol}`);
      setSheet(null);
      void load();
    } catch {
      showToast('Could not create the plan — ask the agent in chat for details');
    }
  }, [userId, sheet, amount, day, load, showToast]);

  const act = useCallback(async (plan: JobDto, action: 'pause' | 'resume' | 'cancel') => {
    if (!userId) return;
    try {
      if (action === 'pause') await api.pauseInvestPlan(plan.id, userId);
      if (action === 'resume') await api.resumeInvestPlan(plan.id, userId);
      if (action === 'cancel') {
        await api.cancelInvestPlan(plan.id, userId);
        showToast('Investment plan cancelled');
      }
      void load();
    } catch {
      showToast('Action failed');
    }
  }, [userId, load, showToast]);

  const sections = (
    <>
      <Text style={styles.section}>Your portfolio</Text>
      {portfolios.length === 0 && <Text style={styles.hint}>No investments yet — start a plan below.</Text>}
      {portfolios.map((p) => (
        <View key={p.accountId} style={styles.card}>
          <Text style={styles.cardTitle}>
            {p.accountName} {p.owner !== 'me' ? `(for ${p.owner})` : ''}
          </Text>
          <Text style={styles.hint}>
            Invested {money(p.totalInvested, p.currency)} · Value {money(p.totalValue, p.currency)} · P/L{' '}
            {money(p.totalProfitLoss, p.currency)}
          </Text>
          {p.holdings.map((h) => (
            <Text key={h.symbol} style={styles.row}>
              {h.symbol}: {h.quantity.toFixed(4)} @ {money(h.avgPrice)} → {money(h.currentValue)} (P/L {money(h.profitLoss)})
            </Text>
          ))}
        </View>
      ))}

      <Text style={styles.section}>Active investment plans</Text>
      {plans.length === 0 && <Text style={styles.hint}>No active plans. Ask the agent "invest 200 every month in VWCE" or start one below.</Text>}
      {plans.map((plan) => (
        <View key={plan.id} style={styles.card}>
          <Text style={styles.cardTitle}>Plan {plan.id.slice(0, 8)} — {plan.status}</Text>
          <Text style={styles.hint}>{plan.payload}</Text>
          <View style={styles.actions}>
            {plan.status === 'PAUSED'
              ? <TouchableOpacity onPress={() => void act(plan, 'resume')}><Text style={styles.link}>Resume</Text></TouchableOpacity>
              : <TouchableOpacity onPress={() => void act(plan, 'pause')}><Text style={styles.link}>Pause</Text></TouchableOpacity>}
            <TouchableOpacity onPress={() => void act(plan, 'cancel')}><Text style={[styles.link, styles.danger]}>Cancel</Text></TouchableOpacity>
          </View>
        </View>
      ))}

      <Text style={styles.section}>Instruments</Text>
      {instruments.map((instrument) => (
        <View key={instrument.symbol} style={styles.card}>
          <View style={styles.cardHeader}>
            <Text style={styles.cardTitle}>{instrument.symbol} — {instrument.name}</Text>
            <Text style={styles.hint}>{money(instrument.price, instrument.currency)}</Text>
          </View>
          <Text style={styles.hint}>
            {instrument.kind} · {instrument.sector} · day {instrument.dayChangePct >= 0 ? '+' : ''}{instrument.dayChangePct.toFixed(1)}%
          </Text>
          <TouchableOpacity onPress={() => setSheet({ symbol: instrument.symbol })} accessibilityLabel={`Start SIP in ${instrument.symbol}`}>
            <Text style={styles.link}>Start monthly plan</Text>
          </TouchableOpacity>
        </View>
      ))}

      <Text style={styles.section}>Recent orders</Text>
      {orders.slice(0, 5).map((order) => (
        <Text key={order.id} style={styles.row}>
          {order.symbol}: {money(order.amount, order.currency)} @ {money(order.price)} ({order.quantity.toFixed(4)})
        </Text>
      ))}
    </>
  );

  return (
    <View style={styles.container}>
      <ScrollView
        contentContainerStyle={styles.content}
        refreshControl={<RefreshControl refreshing={false} onRefresh={() => void load()} />}
      >
        {sections}
      </ScrollView>
      <Modal visible={sheet !== null} transparent animationType="slide" onRequestClose={() => setSheet(null)}>
        <View style={styles.modalBackdrop}>
          <View style={styles.modal}>
            <Text style={styles.modalTitle}>Start monthly investment{sheet ? ` in ${sheet.symbol}` : ''}</Text>
            <Text style={styles.hint}>Amount per month</Text>
            <TextInput style={styles.input} value={amount} onChangeText={setAmount} keyboardType="numeric" accessibilityLabel="Amount per month" />
            <Text style={styles.hint}>Day of month (1-28)</Text>
            <TextInput style={styles.input} value={day} onChangeText={setDay} keyboardType="numeric" accessibilityLabel="Day of month" />
            <View style={styles.actions}>
              <TouchableOpacity onPress={() => setSheet(null)}><Text style={styles.link}>Cancel</Text></TouchableOpacity>
              <TouchableOpacity
                style={styles.button}
                onPress={() => void createPlan()}
                accessibilityLabel="Create investment plan"
              >
                <Text style={styles.buttonText}>Create plan</Text>
              </TouchableOpacity>
            </View>
            <Text style={styles.hint}>You can also ask the agent in chat: “invest 200 every month in {sheet?.symbol ?? 'VWCE'}”.</Text>
          </View>
        </View>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: '#F6FAF8' },
  content: { padding: 14, gap: 10, paddingBottom: 40 },
  section: { fontSize: 17, fontWeight: '700', color: '#10251B', marginTop: 14, marginBottom: 4 },
  card: { backgroundColor: '#FFFFFF', borderRadius: 12, padding: 12, borderWidth: 1, borderColor: '#E1EAE5' },
  cardHeader: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  cardTitle: { fontSize: 14, fontWeight: '700', color: '#10251B', flex: 1, paddingRight: 8 },
  hint: { fontSize: 12, color: '#60756A', marginTop: 3 },
  row: { fontSize: 12, color: '#40564B', marginTop: 4 },
  actions: { flexDirection: 'row', gap: 16, marginTop: 8, alignItems: 'center' },
  link: { color: '#0B6E4F', fontSize: 13, fontWeight: '600' },
  danger: { color: '#B3261E' },
  button: { backgroundColor: '#0B6E4F', borderRadius: 8, paddingVertical: 10, paddingHorizontal: 16 },
  buttonText: { color: '#FFFFFF', fontWeight: '700' },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.4)', justifyContent: 'center', padding: 24 },
  modal: { backgroundColor: '#FFFFFF', borderRadius: 14, padding: 18 },
  modalTitle: { fontSize: 16, fontWeight: '700', color: '#10251B', marginBottom: 8 },
  input: { borderWidth: 1, borderColor: '#CBDAD2', borderRadius: 8, padding: 10, fontSize: 14, marginBottom: 8 },
});
