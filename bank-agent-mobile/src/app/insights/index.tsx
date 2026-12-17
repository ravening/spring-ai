import { useCallback, useMemo, useState } from 'react';
import { FlatList, RefreshControl, StyleSheet, Text, TouchableOpacity, View } from 'react-native';
import { useFocusEffect } from 'expo-router';
import { useApp } from '@/state/AppContext';
import { api } from '@/lib/api';
import { MarkdownView } from '@/components/MarkdownView';
import type { ProactiveInsight } from '@/lib/types';

const TYPE_META: Record<string, { icon: string; label: string }> = {
  SPENDING: { icon: '💸', label: 'Spending' },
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

/**
 * Stored proactive-agent insights. Always available — even when the user muted
 * proactive notifications, the analysis still ran and is listed here.
 */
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
    const present = new Set(items.map((i) => i.type));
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
        keyExtractor={(t) => t}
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
          return (
            <View style={styles.card}>
              <View style={styles.cardHeader}>
                <Text style={styles.cardTitle}>{meta.icon} {item.title}</Text>
                <Text style={styles.cardTime}>{timeLabel(item.createdAt)}</Text>
              </View>
              <MarkdownView content={item.body} />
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
  empty: { textAlign: 'center', color: '#60756A', marginTop: 48, paddingHorizontal: 24 },
});
