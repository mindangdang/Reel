import { Redirect, useLocalSearchParams } from 'expo-router';
import { Conversations } from '@/features/activity-connections/Conversations';
import { JointRequestCards } from '@/features/joint-experiences/JointRequestCards';

export default function SocialTab() {
  const { section } = useLocalSearchParams<{ section?: string }>();
  if (section === 'notices') return <Redirect href="/notifications?section=programs" />;
  return <Conversations jointRequests={<JointRequestCards />} />;
}
