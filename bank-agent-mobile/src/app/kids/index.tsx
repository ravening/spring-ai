import { useCallback, useState } from 'react';
import {
  FlatList, Modal, RefreshControl, StyleSheet, Text, TextInput, TouchableOpacity, View,
} from 'react-native';
import { useFocusEffect } from 'expo-router';
import { useApp } from '@/state/AppContext';
import { api } from '@/lib/api';
import type { KidsAccount, ProjectionPoint } from '@/lib/types';

function money(value: number, currency = ''): string {
  return `${value.toFixed(2)}${currency ? ` ${currency}` : ''}`;
}

/**
 * Custodial kids accounts: parent-controlled until the child turns 18, with a
 * compound-growth projection chart (plain Views, no chart dependency).
 */
export default function KidsScreen() {
  const { userId, showToast } = useApp();
  const [accounts, setAccounts] = useState<KidsAccount[]>([]);
  const [projection, setProjection] = useState<ProjectionPoint[]>([]);
  const [selected, setSelected] = useState<KidsAccount | null>(null);
  const [modal, setModal] = useState(false);
  const [childName, setChildName] = useState('');
  const [birthDate, setBirthDate] = useState('2018-01-01');
  const [depositAmount, setDepositAmount] = useState('100');

  const load = useCallback(async () => {
    if (!userId) return;
    try {
      setAccounts(await api.listKidsAccounts(userId));
    } catch {
      showToast('Could not load kids accounts');
    }
  }, [userId, showToast]);

  useFocusEffect(useCallback(() => { void load(); }, [load]));

  const open = useCallback(async (account: KidsAccount) => {
    setSelected(account);
    setProjection([]);
    if (!userId) return;
    try {
      const years = Math.max(1, 18 - Math.max(0, Math.floor((Date.now() - new Date(account.birthDate).getTime()) / 31_557_600_000)));
      setProjection(await api.kidsProjection(userId, account.accountId, 100, years, 7));
    } catch {
      setProjection([]);
    }
  }, [userId]);

  const create = useCallback(async () => {
    if (!userId) return;
    try {
      await api.createKidsAccount(userId, childName.trim(), birthDate.trim());
      showToast('Kids account opened — parent-controlled until 18');
      setModal(false);
      setChildName('');
      void load();
    } catch {
      showToast('Could not open the account (check name and date yyyy-MM-dd)');
    }
  }, [userId, childName, birthDate, load, showToast]);

  const deposit = useCallback(async () => {
    if (!userId || !selected) return;
    try {
      const accounts_ = await api.listAccounts(userId);
      const checking = accounts_.find((a) => a.type === 'CHECKING') ?? accounts_[0];
      await api.depositToKids(userId, selected.accountId, checking.accountId, Number(depositAmount) || 0);
      showToast('Deposited to kids account');
      void load();
      void open(selected);
    } catch {
      showToast('Deposit failed');
    }
  }, [userId, selected, depositAmount, load, open, showToast]);

  const maxValue = Math.max(1, ...projection.map((p) => p.value));

  return (
    <View style={styles.container}>
      <FlatList
        data={accounts}
        keyExtractor={(item) => item.accountId}
        refreshControl={<RefreshControl refreshing={false} onRefresh={() => void load()} />}
        contentContainerStyle={styles.list}
        ListHeaderComponent={
          <TouchableOpacity style={styles.button} onPress={() => setModal(true)} accessibilityLabel="Open kids account">
            <Text style={styles.buttonText}>＋ Open kids account</Text>
          </TouchableOpacity>
        }
        renderItem={({ item }) => (
          <TouchableOpacity style={styles.card} onPress={() => void open(item)} accessibilityLabel={`Kids account for ${item.childName}`}>
            <View style={styles.cardHeader}>
              <Text style={styles.cardTitle}>🧒 {item.childName}</Text>
              <Text style={[styles.badge, item.adult ? styles.badgeAdult : styles.badgeMinor]}>
                {item.adult ? 'adult' : 'parent-controlled until 18'}
              </Text>
            </View>
            <Text style={styles.hint}>Balance: {money(item.balance, item.currency)} · born {item.birthDate}</Text>
          </TouchableOpacity>
        )}
        ListEmptyComponent={<Text style={styles.empty}>No kids accounts yet. Open one for your child — you control it until they turn 18.</Text>}
      />

      {selected && (
        <View style={styles.detail}>
          <Text style={styles.section}>{selected.childName} — projection of 100/month at 7%/year</Text>
          <View style={styles.chart}>
            {projection.filter((p) => p.year % Math.max(1, Math.floor(projection.length / 6)) === 0 || p.year === projection.length)
              .map((p) => (
                <View key={p.year} style={styles.barWrap}>
                  <View style={[styles.bar, { height: Math.max(4, (p.value / maxValue) * 120) }]} />
                  <Text style={styles.barLabel}>{p.year}y</Text>
                </View>
              ))}
          </View>
          {projection.length > 0 && (
            <Text style={styles.hint}>
              In {projection.length} years (age 18): about {money(projection[projection.length - 1].value, selected.currency)}
            </Text>
          )}
          <View style={styles.actions}>
            <TextInput
              style={[styles.input, styles.inputSmall]}
              value={depositAmount}
              onChangeText={setDepositAmount}
              keyboardType="numeric"
              accessibilityLabel="Deposit amount"
            />
            <TouchableOpacity style={styles.button} onPress={() => void deposit()} accessibilityLabel="Deposit to kids account">
              <Text style={styles.buttonText}>Deposit</Text>
            </TouchableOpacity>
          </View>
        </View>
      )}

      <Modal visible={modal} transparent animationType="slide" onRequestClose={() => setModal(false)}>
        <View style={styles.modalBackdrop}>
          <View style={styles.modal}>
            <Text style={styles.modalTitle}>Open a custodial kids account</Text>
            <Text style={styles.hint}>Child's name</Text>
            <TextInput style={styles.input} value={childName} onChangeText={setChildName} accessibilityLabel="Child name" />
            <Text style={styles.hint}>Birth date (yyyy-MM-dd)</Text>
            <TextInput style={styles.input} value={birthDate} onChangeText={setBirthDate} autoCapitalize="none" accessibilityLabel="Birth date" />
            <View style={styles.actions}>
              <TouchableOpacity onPress={() => setModal(false)}><Text style={styles.link}>Cancel</Text></TouchableOpacity>
              <TouchableOpacity style={styles.button} onPress={() => void create()} accessibilityLabel="Create kids account">
                <Text style={styles.buttonText}>Open account</Text>
              </TouchableOpacity>
            </View>
          </View>
        </View>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: '#F6FAF8' },
  list: { padding: 14, gap: 10 },
  card: { backgroundColor: '#FFFFFF', borderRadius: 12, padding: 14, borderWidth: 1, borderColor: '#E1EAE5' },
  cardHeader: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  cardTitle: { fontSize: 15, fontWeight: '700', color: '#10251B' },
  badge: { fontSize: 10, fontWeight: '700', paddingHorizontal: 8, paddingVertical: 3, borderRadius: 10 },
  badgeMinor: { backgroundColor: '#FFF4E0', color: '#8A5A00' },
  badgeAdult: { backgroundColor: '#E8F3ED', color: '#0B6E4F' },
  hint: { fontSize: 12, color: '#60756A', marginTop: 4 },
  empty: { textAlign: 'center', color: '#60756A', marginTop: 48, paddingHorizontal: 24 },
  button: { backgroundColor: '#0B6E4F', borderRadius: 8, paddingVertical: 10, paddingHorizontal: 16, alignItems: 'center' },
  buttonText: { color: '#FFFFFF', fontWeight: '700' },
  detail: { backgroundColor: '#FFFFFF', borderTopWidth: 1, borderColor: '#E1EAE5', padding: 14 },
  section: { fontSize: 15, fontWeight: '700', color: '#10251B', marginBottom: 8 },
  chart: { flexDirection: 'row', alignItems: 'flex-end', gap: 6, height: 140, paddingVertical: 6 },
  barWrap: { flex: 1, alignItems: 'center', justifyContent: 'flex-end', height: '100%' },
  bar: { width: '70%', backgroundColor: '#0B6E4F', borderRadius: 4 },
  barLabel: { fontSize: 10, color: '#60756A', marginTop: 4 },
  actions: { flexDirection: 'row', gap: 10, marginTop: 10, alignItems: 'center' },
  input: { flex: 1, borderWidth: 1, borderColor: '#CBDAD2', borderRadius: 8, padding: 10, fontSize: 14 },
  inputSmall: { maxWidth: 110 },
  link: { color: '#0B6E4F', fontSize: 13, fontWeight: '600' },
  modalBackdrop: { flex: 1, backgroundColor: 'rgba(0,0,0,0.4)', justifyContent: 'center', padding: 24 },
  modal: { backgroundColor: '#FFFFFF', borderRadius: 14, padding: 18 },
  modalTitle: { fontSize: 16, fontWeight: '700', color: '#10251B', marginBottom: 8 },
});
