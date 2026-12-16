import { z } from 'zod';

export const routeState = z.enum(['ready', 'checking', 'too_far', 'unavailable']);

export const discoveryPreferences = z.object({
  ageTolerance: z.number().int().min(0).max(10),
  maxTravelMinutes: z.number().int().min(1).max(180),
});
