import { useCallback, useMemo, useState } from 'react';
import { FlatList, RefreshControl, StyleSheet, Text, TouchableOpacity, View } from 'react-native';
import { useFocusEffect } from 'expo-router';
import { useApp } from '@/state/AppContext';
import { api } from '@/lib/api';
import { MarkdownView } from '@/components/MarkdownView';
import { formatAmounts, formatMoney, formatPercent, parseInsightDetail } from '@/lib/insightDetails';
import type { ProactiveInsight, ProactiveInsightDetail, SpendingProjection } from '@/lib/types';

const TYPE_META: Record<string, { icon: string; label: string }> = {
  SPENDING: { icon: '💸', label: 'Spending' },
  WEEKLY_SPENDING: { icon: '🌱', label: 'Weekly digest' },
  YEARLY_SPENDING: { icon: '📆', label: 'Yearly summary' },
  UPCOMING: { icon: '🗓️', label: 'Upcoming payments' },
  PORTFOLIO: { icon: '📈', label: 'Investments' },
  MONTHLY: { icon: '🧾', label: 'Monthly insight' },
  MARKET: { icon: '🌍', label: 'Market' },
  KIDS: { icon: '🧒', label: 'Kids' },
};

function timeLabel(epochMs: number): string {
  const date = new Date(epochMs);
  if (Number.isNaN(date.getTime())) return '';
  return date.toLocaleString([], { month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit' });
}

function ProjectionRow({ projection }: { projection: SpendingProjection }) {
  if (!projection.available) {
    return <Text style={styles.projectionUnavailable}>{projection.currency}: {projection.reason ?? 'Projection unavailable'}</Text>;
  }
  return (
    <View style={styles.projectionRow}>
      <Text style={styles.projectionTitle}>{projection.symbol} · {projection.currency}</Text>
      <Text style={styles.projectionText}>Relevant spending: {formatMoney(projection.invested, projection.currency)}</Text>
      <Text style={styles.projectionText}>
        January 1 lump sum: {formatMoney(projection.beginningOfYearValue, projection.currency)}{' '}
        ({formatMoney(projection.beginningOfYearGain, projection.currency)}, {formatPercent(projection.beginningOfYearReturnPct)})
      </Text>
      <Text style={styles.projectionText}>
        Each purchase date: {formatMoney(projection.transactionDateValue, projection.currency)}{' '}
        ({formatMoney(projection.transactionDateGain, projection.currency)}, {formatPercent(projection.transactionDateReturnPct)})
      </Text>
    </View>
  );
}

function InsightDetails({ detail }: { detail: ProactiveInsightDetail }) {
  const projections = detail.projections ?? [];
  if (!projections.length && !detail.unknownCount) return null;
  return (
    <View style={styles.detailBox}>
      {!!detail.unknownCount && (
        <Text style={styles.unknownText}>
          {detail.unknownCount} unclassified transactions ({formatAmounts(detail.unknownByCurrency)}) are excluded from category comparisons.
        </Text>
      )}
      {!!projections.length && <Text style={styles.detailTitle}>Hypothetical scenarios</Text>}
      {projections.map((projection, index) => (
        <ProjectionRow key={`${projection.symbol}-${projection.currency}-${index}`} projection={projection} />
      ))}
      {!!detail.disclaimer && <Text style={styles.disclaimer}>{detail.disclaimer}</Text>}
    </View>
  );
}

export default function InsightsScreen() {
  const { userId, settings, showToast } = useApp();
  const [items, setItems] = useState<ProactiveInsight[]>([]);
  const [filter, setFilter] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!userId) return;
    try {
      const rows = await api.getInsights(userId, filter ?? undefined, 100);
      setItems(rows);
    } catch {
      showToast('Could not load insights');
    }
  }, [userId, filter, showToast]);

  useFocusEffect(useCallback(() => { void load(); }, [load]));

  const types = useMemo(() => {
    const present = new Set(items.map((item) => item.type));
    return [...present].sort();
  }, [items]);

  return (
    <View style={styles.container}>
      <FlatList
        data={types}
        horizontal
        showsHorizontalScrollIndicator={false}
        style={styles.filterRow}
        contentContainerStyle={styles.filterRowContent}
        keyExtractor={(type) => type}
        ListHeaderComponent={
          <TouchableOpacity
            style={[styles.chip, filter === null && styles.chipActive]}
            onPress={() => setFilter(null)}
          >
            <Text style={[styles.chipText, filter === null && styles.chipTextActive]}>All</Text>
          </TouchableOpacity>
        }
        renderItem={({ item }) => (
          <TouchableOpacity
            style={[styles.chip, filter === item && styles.chipActive]}
            onPress={() => setFilter(filter === item ? null : item)}
          >
            <Text style={[styles.chipText, filter === item && styles.chipTextActive]}>
              {TYPE_META[item]?.icon} {TYPE_META[item]?.label ?? item}
            </Text>
          </TouchableOpacity>
        )}
      />
      <FlatList
        data={items}
        keyExtractor={(item) => String(item.id)}
        refreshControl={<RefreshControl refreshing={false} onRefresh={() => void load()} />}
        contentContainerStyle={styles.list}
        renderItem={({ item }) => {
          const meta = TYPE_META[item.type] ?? { icon: '🔔', label: item.type };
          const detail = parseInsightDetail(item.detail);
          return (
            <View style={styles.card}>
              <View style={styles.cardHeader}>
                <Text style={styles.cardTitle}>{meta.icon} {item.title}</Text>
                <Text style={styles.cardTime}>{timeLabel(item.createdAt)}</Text>
              </View>
              <MarkdownView content={item.body} />
              <InsightDetails detail={detail} />
            </View>
          );
        }}
        ListEmptyComponent={
          <Text style={styles.empty}>
            {settings.notificationsEnabled
              ? 'No insights yet. The proactive agent analyzes your account in the background and results appear here.'
              : 'Notifications are muted, but insights are still analyzed in the background and will appear here.'}
          </Text>
        }
      />
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: '#F6FAF8' },
  filterRow: { flexGrow: 0, borderBottomWidth: 1, borderColor: '#E1EAE5', backgroundColor: '#FFFFFF' },
  filterRowContent: { paddingHorizontal: 10, paddingVertical: 8, gap: 8 },
  chip: { paddingHorizontal: 12, paddingVertical: 6, borderRadius: 16, borderWidth: 1, borderColor: '#CBDAD2' },
  chipActive: { backgroundColor: '#0B6E4F', borderColor: '#0B6E4F' },
  chipText: { fontSize: 12, color: '#10251B' },
  chipTextActive: { color: '#FFFFFF', fontWeight: '700' },
  list: { padding: 12, gap: 12 },
  card: { backgroundColor: '#FFFFFF', borderRadius: 12, padding: 14, borderWidth: 1, borderColor: '#E1EAE5' },
  cardHeader: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', marginBottom: 6 },
  cardTitle: { flex: 1, fontSize: 14, fontWeight: '700', color: '#10251B', paddingRight: 8 },
  cardTime: { fontSize: 11, color: '#8A9C92' },
  detailBox: { marginTop: 12, padding: 10, borderRadius: 8, backgroundColor: '#F0F7F3', gap: 6 },
  detailTitle: { fontSize: 13, fontWeight: '700', color: '#0B6E4F' },
  projectionRow: { gap: 3, paddingVertical: 4 },
  projectionTitle: { fontSize: 13, fontWeight: '700', color: '#10251B' },
  projectionText: { fontSize: 12, color: '#40564B' },
  projectionUnavailable: { fontSize: 12, color: '#60756A' },
  unknownText: { fontSize: 12, color: '#60756A' },
  disclaimer: { fontSize: 11, lineHeight: 16, color: '#60756A', marginTop: 4 },
  empty: { textAlign: 'center', color: '#60756A', marginTop: 48, paddingHorizontal: 24 },
});
