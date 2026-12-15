import type { ReactNode } from 'react';
import { KeyboardAvoidingView, Modal, Platform, ScrollView, StyleSheet, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Heading, IconButton, Row, useColors } from '@/components/ui';

export function MomentDialog({ title, onClose, children }: { title: string; onClose: () => void; children: ReactNode }) {
  const colors = useColors();
  const insets = useSafeAreaInsets();
  return <Modal visible animationType="none" transparent accessibilityLabel={title} onRequestClose={onClose}>
    <KeyboardAvoidingView behavior={Platform.OS === 'ios' ? 'padding' : undefined} style={[styles.backdrop, { backgroundColor: colors.overlay }]}>
      <View accessibilityViewIsModal style={[styles.panel, { backgroundColor: colors.surface,
        paddingBottom: Math.max(14, insets.bottom), borderColor: colors.border }]}>
        <Row style={{ justifyContent: 'space-between' }}>
          <Heading title={title} />
          <IconButton name="x" label="닫기" onPress={onClose} />
        </Row>
        <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={{ gap: 12, paddingBottom: 6 }}>
          {children}
        </ScrollView>
      </View>
    </KeyboardAvoidingView>
  </Modal>;
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, justifyContent: 'flex-end', alignItems: 'center' },
  panel: { width: '100%', maxWidth: 550, maxHeight: '90%', paddingTop: 12, paddingHorizontal: 16, gap: 8,
    borderTopLeftRadius: 22, borderTopRightRadius: 22, borderWidth: StyleSheet.hairlineWidth },
});
