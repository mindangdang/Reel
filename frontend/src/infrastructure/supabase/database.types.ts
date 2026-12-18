export type Json = string | number | boolean | null | { [key: string]: Json | undefined } | Json[];

export type Database = {
  public: {
    Tables: {
      app_config: {
        Row: {
          accuracy_m: number;
          age_gap: number;
          cancellation_hours: number;
          checkin_after: number;
          checkin_before: number;
          checkin_min: number;
          deposit_amount: number;
          deposit_min: number;
          first_meeting_days: number;
          group_max: number;
          group_min: number;
          min_age: number;
          overlap_minutes: number;
          prefilter_m: number;
          radius_m: number;
          singleton: boolean;
          transit_max: number;
          w_activity: number;
          w_age: number;
          w_interest: number;
          w_transit: number;
        };
        ComputedFields: never;
        Insert: {
          accuracy_m?: number;
          age_gap?: number;
          cancellation_hours?: number;
          checkin_after?: number;
          checkin_before?: number;
          checkin_min?: number;
          deposit_amount?: number;
          deposit_min?: number;
          first_meeting_days?: number;
          group_max?: number;
          group_min?: number;
          min_age?: number;
          overlap_minutes?: number;
          prefilter_m?: number;
          radius_m?: number;
          singleton?: boolean;
          transit_max?: number;
          w_activity?: number;
          w_age?: number;
          w_interest?: number;
          w_transit?: number;
        };
        Update: {
          accuracy_m?: number;
          age_gap?: number;
          cancellation_hours?: number;
          checkin_after?: number;
          checkin_before?: number;
          checkin_min?: number;
          deposit_amount?: number;
          deposit_min?: number;
          first_meeting_days?: number;
          group_max?: number;
          group_min?: number;
          min_age?: number;
          overlap_minutes?: number;
          prefilter_m?: number;
          radius_m?: number;
          singleton?: boolean;
          transit_max?: number;
          w_activity?: number;
          w_age?: number;
          w_interest?: number;
          w_transit?: number;
        };
        Relationships: [];
      };
      audit_logs: {
        Row: {
          actor: string | null;
          created_at: string;
          entity: string | null;
          event: string;
          id: number;
        };
        ComputedFields: never;
        Insert: {
          actor?: string | null;
          created_at: string;
          entity?: string | null;
          event: string;
          id?: never;
        };
        Update: {
          actor?: string | null;
          created_at?: string;
          entity?: string | null;
          event?: string;
          id?: never;
        };
        Relationships: [];
      };
      chat_policy_revisions: {
        Row: {
          revision: number;
          viewer: string;
        };
        ComputedFields: never;
        Insert: {
          revision?: number;
          viewer: string;
        };
        Update: {
          revision?: number;
          viewer?: string;
        };
        Relationships: [
          {
            foreignKeyName: "chat_policy_revisions_viewer_fkey";
            columns: ["viewer"];
            isOneToOne: true;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      deposits: {
        Row: {
          amount: number;
          id: string;
          meeting_id: string;
          status: string;
          user_id: string;
          version: number;
        };
        ComputedFields: never;
        Insert: {
          amount: number;
          id?: string;
          meeting_id: string;
          status: string;
          user_id: string;
          version: number;
        };
        Update: {
          amount?: number;
          id?: string;
          meeting_id?: string;
          status?: string;
          user_id?: string;
          version?: number;
        };
        Relationships: [
          {
            foreignKeyName: "deposits_meeting_id_user_id_version_fkey";
            columns: ["meeting_id", "user_id", "version"];
            isOneToOne: true;
            referencedRelation: "meeting_participants";
            referencedColumns: ["meeting_id", "user_id", "version"];
          },
        ];
      };
      device_tokens: {
        Row: {
          app_version: string | null;
          created_at: string;
          installation: string | null;
          invalidated_at: string | null;
          last_seen_at: string | null;
          platform: string | null;
          registration_id: string;
          token: string;
          transport: string;
          transport_environment: string | null;
          user_id: string;
          valid_until: string | null;
        };
        ComputedFields: never;
        Insert: {
          app_version?: string | null;
          created_at: string;
          installation?: string | null;
          invalidated_at?: string | null;
          last_seen_at?: string | null;
          platform?: string | null;
          registration_id?: string;
          token: string;
          transport?: string;
          transport_environment?: string | null;
          user_id: string;
          valid_until?: string | null;
        };
        Update: {
          app_version?: string | null;
          created_at?: string;
          installation?: string | null;
          invalidated_at?: string | null;
          last_seen_at?: string | null;
          platform?: string | null;
          registration_id?: string;
          token?: string;
          transport?: string;
          transport_environment?: string | null;
          user_id?: string;
          valid_until?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "device_tokens_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      discovery_revisions: {
        Row: {
          revision: number;
          viewer: string;
        };
        ComputedFields: never;
        Insert: {
          revision?: number;
          viewer: string;
        };
        Update: {
          revision?: number;
          viewer?: string;
        };
        Relationships: [
          {
            foreignKeyName: "discovery_revisions_viewer_fkey";
            columns: ["viewer"];
            isOneToOne: true;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      disputes: {
        Row: {
          created_at: string;
          deposit_id: string;
          id: string;
          reason: string;
          status: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          created_at: string;
          deposit_id: string;
          id?: string;
          reason: string;
          status?: string;
          user_id: string;
        };
        Update: {
          created_at?: string;
          deposit_id?: string;
          id?: string;
          reason?: string;
          status?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "disputes_deposit_id_fkey";
            columns: ["deposit_id"];
            isOneToOne: true;
            referencedRelation: "deposits";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "disputes_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      face_verifications: {
        Row: {
          id: number;
          photo_path: string;
          provider: string;
          reference: string;
          user_id: string;
          verified_at: string;
        };
        ComputedFields: never;
        Insert: {
          id?: never;
          photo_path: string;
          provider: string;
          reference: string;
          user_id: string;
          verified_at: string;
        };
        Update: {
          id?: never;
          photo_path?: string;
          provider?: string;
          reference?: string;
          user_id?: string;
          verified_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: "face_verifications_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      group_invitations: {
        Row: {
          created_at: string;
          group_id: string;
          invitee: string;
          sender: string | null;
          status: string;
        };
        ComputedFields: never;
        Insert: {
          created_at: string;
          group_id: string;
          invitee: string;
          sender?: string | null;
          status?: string;
        };
        Update: {
          created_at?: string;
          group_id?: string;
          invitee?: string;
          sender?: string | null;
          status?: string;
        };
        Relationships: [
          {
            foreignKeyName: "group_invitations_group_id_fkey";
            columns: ["group_id"];
            isOneToOne: false;
            referencedRelation: "groups";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "group_invitations_invitee_fkey";
            columns: ["invitee"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
          {
            foreignKeyName: "group_invitations_sender_fkey";
            columns: ["sender"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      group_members: {
        Row: {
          group_id: string;
          joined_at: string;
          last_read_at: string | null;
          left_at: string | null;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          group_id: string;
          joined_at: string;
          last_read_at?: string | null;
          left_at?: string | null;
          user_id: string;
        };
        Update: {
          group_id?: string;
          joined_at?: string;
          last_read_at?: string | null;
          left_at?: string | null;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "group_members_group_id_fkey";
            columns: ["group_id"];
            isOneToOne: false;
            referencedRelation: "groups";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "group_members_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      groups: {
        Row: {
          activated_at: string | null;
          created_at: string;
          creator: string | null;
          deadline: string | null;
          description: string;
          first_verified_at: string | null;
          id: string;
          name: string;
          status: string;
        };
        ComputedFields: never;
        Insert: {
          activated_at?: string | null;
          created_at?: string;
          creator?: string | null;
          deadline?: string | null;
          description: string;
          first_verified_at?: string | null;
          id?: string;
          name: string;
          status?: string;
        };
        Update: {
          activated_at?: string | null;
          created_at?: string;
          creator?: string | null;
          deadline?: string | null;
          description?: string;
          first_verified_at?: string | null;
          id?: string;
          name?: string;
          status?: string;
        };
        Relationships: [
          {
            foreignKeyName: "groups_creator_fkey";
            columns: ["creator"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      identity_verifications: {
        Row: {
          id: number;
          provider: string;
          reference: string;
          user_id: string;
          verified_at: string;
        };
        ComputedFields: never;
        Insert: {
          id?: never;
          provider: string;
          reference: string;
          user_id: string;
          verified_at: string;
        };
        Update: {
          id?: never;
          provider?: string;
          reference?: string;
          user_id?: string;
          verified_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: "identity_verifications_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      interests: {
        Row: {
          catalog_category: string | null;
          catalog_category_order: number | null;
          catalog_item_order: number | null;
          id: string;
          label: string;
        };
        ComputedFields: never;
        Insert: {
          catalog_category?: string | null;
          catalog_category_order?: number | null;
          catalog_item_order?: number | null;
          id: string;
          label: string;
        };
        Update: {
          catalog_category?: string | null;
          catalog_category_order?: number | null;
          catalog_item_order?: number | null;
          id?: string;
          label?: string;
        };
        Relationships: [];
      };
      meeting_candidates: {
        Row: {
          id: string;
          meeting_id: string;
          starts_at: string;
          version: number;
        };
        ComputedFields: never;
        Insert: {
          id?: string;
          meeting_id: string;
          starts_at: string;
          version: number;
        };
        Update: {
          id?: string;
          meeting_id?: string;
          starts_at?: string;
          version?: number;
        };
        Relationships: [
          {
            foreignKeyName: "meeting_candidates_meeting_id_fkey";
            columns: ["meeting_id"];
            isOneToOne: false;
            referencedRelation: "meetings";
            referencedColumns: ["id"];
          },
        ];
      };
      meeting_checkins: {
        Row: {
          checked_at: string;
          meeting_id: string;
          status: string;
          user_id: string;
          version: number;
        };
        ComputedFields: never;
        Insert: {
          checked_at: string;
          meeting_id: string;
          status?: string;
          user_id: string;
          version: number;
        };
        Update: {
          checked_at?: string;
          meeting_id?: string;
          status?: string;
          user_id?: string;
          version?: number;
        };
        Relationships: [
          {
            foreignKeyName: "meeting_checkins_meeting_id_user_id_version_fkey";
            columns: ["meeting_id", "user_id", "version"];
            isOneToOne: true;
            referencedRelation: "meeting_participants";
            referencedColumns: ["meeting_id", "user_id", "version"];
          },
        ];
      };
      meeting_participants: {
        Row: {
          meeting_id: string;
          state: string;
          user_id: string;
          version: number;
        };
        ComputedFields: never;
        Insert: {
          meeting_id: string;
          state: string;
          user_id: string;
          version: number;
        };
        Update: {
          meeting_id?: string;
          state?: string;
          user_id?: string;
          version?: number;
        };
        Relationships: [
          {
            foreignKeyName: "meeting_participants_meeting_id_fkey";
            columns: ["meeting_id"];
            isOneToOne: false;
            referencedRelation: "meetings";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "meeting_participants_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      meeting_revisions: {
        Row: {
          meeting_id: string;
          revision: number;
        };
        ComputedFields: never;
        Insert: {
          meeting_id: string;
          revision?: number;
        };
        Update: {
          meeting_id?: string;
          revision?: number;
        };
        Relationships: [
          {
            foreignKeyName: "meeting_revisions_meeting_id_fkey";
            columns: ["meeting_id"];
            isOneToOne: true;
            referencedRelation: "meetings";
            referencedColumns: ["id"];
          },
        ];
      };
      meeting_votes: {
        Row: {
          candidate_id: string;
          meeting_id: string | null;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          candidate_id: string;
          meeting_id?: string | null;
          user_id: string;
        };
        Update: {
          candidate_id?: string;
          meeting_id?: string | null;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "meeting_votes_meeting_id_candidate_id_fkey";
            columns: ["meeting_id", "candidate_id"];
            isOneToOne: false;
            referencedRelation: "meeting_candidates";
            referencedColumns: ["meeting_id", "id"];
          },
          {
            foreignKeyName: "meeting_votes_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      meetings: {
        Row: {
          address: string;
          closed_at: string | null;
          created_at: string;
          deposit_amount: number;
          group_id: string;
          id: string;
          place: string;
          point: unknown;
          proposer: string | null;
          starts_at: string | null;
          status: string;
          title: string;
          verified_at: string | null;
          version: number;
        };
        ComputedFields: never;
        Insert: {
          address: string;
          closed_at?: string | null;
          created_at: string;
          deposit_amount: number;
          group_id: string;
          id?: string;
          place: string;
          point: unknown;
          proposer?: string | null;
          starts_at?: string | null;
          status?: string;
          title: string;
          verified_at?: string | null;
          version?: number;
        };
        Update: {
          address?: string;
          closed_at?: string | null;
          created_at?: string;
          deposit_amount?: number;
          group_id?: string;
          id?: string;
          place?: string;
          point?: unknown;
          proposer?: string | null;
          starts_at?: string | null;
          status?: string;
          title?: string;
          verified_at?: string | null;
          version?: number;
        };
        Relationships: [
          {
            foreignKeyName: "meetings_group_id_fkey";
            columns: ["group_id"];
            isOneToOne: false;
            referencedRelation: "groups";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "meetings_proposer_fkey";
            columns: ["proposer"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      messages: {
        Row: {
          activity_id: string | null;
          author: string | null;
          body: string;
          created_at: string;
          group_id: string;
          id: string;
          kind: string;
          reply_id: string | null;
        };
        ComputedFields: never;
        Insert: {
          activity_id?: string | null;
          author?: string | null;
          body: string;
          created_at: string;
          group_id: string;
          id?: string;
          kind?: string;
          reply_id?: string | null;
        };
        Update: {
          activity_id?: string | null;
          author?: string | null;
          body?: string;
          created_at?: string;
          group_id?: string;
          id?: string;
          kind?: string;
          reply_id?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "messages_author_fkey";
            columns: ["author"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
          {
            foreignKeyName: "messages_group_id_fkey";
            columns: ["group_id"];
            isOneToOne: false;
            referencedRelation: "groups";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "messages_group_id_reply_id_fkey";
            columns: ["group_id", "reply_id"];
            isOneToOne: false;
            referencedRelation: "messages";
            referencedColumns: ["group_id", "id"];
          },
        ];
      };
      notifications: {
        Row: {
          body: string;
          chat_author: string | null;
          created_at: string;
          experience_kind: string | null;
          id: string;
          path: string | null;
          private_post: string | null;
          push_attempts: number;
          push_lease_until: string | null;
          push_processed_at: string | null;
          read_at: string | null;
          title: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          body: string;
          chat_author?: string | null;
          created_at: string;
          experience_kind?: string | null;
          id?: string;
          path?: string | null;
          private_post?: string | null;
          push_attempts?: number;
          push_lease_until?: string | null;
          push_processed_at?: string | null;
          read_at?: string | null;
          title: string;
          user_id: string;
        };
        Update: {
          body?: string;
          chat_author?: string | null;
          created_at?: string;
          experience_kind?: string | null;
          id?: string;
          path?: string | null;
          private_post?: string | null;
          push_attempts?: number;
          push_lease_until?: string | null;
          push_processed_at?: string | null;
          read_at?: string | null;
          title?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "notifications_chat_author_fkey";
            columns: ["chat_author"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
          {
            foreignKeyName: "notifications_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      payment_transactions: {
        Row: {
          created_at: string;
          deposit_id: string;
          id: string;
          idempotency_key: string;
          kind: string;
          provider: string;
          status: string;
        };
        ComputedFields: never;
        Insert: {
          created_at: string;
          deposit_id: string;
          id?: string;
          idempotency_key: string;
          kind: string;
          provider: string;
          status: string;
        };
        Update: {
          created_at?: string;
          deposit_id?: string;
          id?: string;
          idempotency_key?: string;
          kind?: string;
          provider?: string;
          status?: string;
        };
        Relationships: [
          {
            foreignKeyName: "payment_transactions_deposit_id_fkey";
            columns: ["deposit_id"];
            isOneToOne: false;
            referencedRelation: "deposits";
            referencedColumns: ["id"];
          },
        ];
      };
      private_chat_revisions: {
        Row: {
          revision: number;
          viewer: string;
        };
        ComputedFields: never;
        Insert: {
          revision?: number;
          viewer: string;
        };
        Update: {
          revision?: number;
          viewer?: string;
        };
        Relationships: [];
      };
      private_user_data: {
        Row: {
          accepting_invites: boolean;
          age_tolerance: number;
          birth_date: string | null;
          created_at: string;
          face_at: string | null;
          identity_at: string | null;
          max_travel_minutes: number;
          notifications_enabled: boolean;
          status: string;
          terms_at: string | null;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          accepting_invites?: boolean;
          age_tolerance?: number;
          birth_date?: string | null;
          created_at?: string;
          face_at?: string | null;
          identity_at?: string | null;
          max_travel_minutes?: number;
          notifications_enabled?: boolean;
          status?: string;
          terms_at?: string | null;
          user_id: string;
        };
        Update: {
          accepting_invites?: boolean;
          age_tolerance?: number;
          birth_date?: string | null;
          created_at?: string;
          face_at?: string | null;
          identity_at?: string | null;
          max_travel_minutes?: number;
          notifications_enabled?: boolean;
          status?: string;
          terms_at?: string | null;
          user_id?: string;
        };
        Relationships: [];
      };
      profiles: {
        Row: {
          bio: string;
          gender: string;
          last_active: string;
          nickname: string;
          photo_path: string;
          region: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          bio: string;
          gender: string;
          last_active?: string;
          nickname: string;
          photo_path: string;
          region: string;
          user_id: string;
        };
        Update: {
          bio?: string;
          gender?: string;
          last_active?: string;
          nickname?: string;
          photo_path?: string;
          region?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "profiles_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: true;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      reports: {
        Row: {
          created_at: string;
          id: string;
          reason: string;
          reporter: string | null;
          status: string;
          target_group: string | null;
          target_message: string | null;
          target_user: string | null;
        };
        ComputedFields: never;
        Insert: {
          created_at: string;
          id?: string;
          reason: string;
          reporter?: string | null;
          status?: string;
          target_group?: string | null;
          target_message?: string | null;
          target_user?: string | null;
        };
        Update: {
          created_at?: string;
          id?: string;
          reason?: string;
          reporter?: string | null;
          status?: string;
          target_group?: string | null;
          target_message?: string | null;
          target_user?: string | null;
        };
        Relationships: [
          {
            foreignKeyName: "reports_reporter_fkey";
            columns: ["reporter"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
          {
            foreignKeyName: "reports_target_group_fkey";
            columns: ["target_group"];
            isOneToOne: false;
            referencedRelation: "groups";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "reports_target_message_fkey";
            columns: ["target_message"];
            isOneToOne: false;
            referencedRelation: "messages";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "reports_target_user_fkey";
            columns: ["target_user"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      transit_time_cache: {
        Row: {
          checked_at: string;
          expires_at: string;
          from_id: string;
          from_revision: string;
          minutes: number | null;
          provider: string;
          route_status: string;
          to_id: string;
          to_revision: string;
        };
        ComputedFields: never;
        Insert: {
          checked_at?: string;
          expires_at: string;
          from_id: string;
          from_revision: string;
          minutes?: number | null;
          provider?: string;
          route_status?: string;
          to_id: string;
          to_revision: string;
        };
        Update: {
          checked_at?: string;
          expires_at?: string;
          from_id?: string;
          from_revision?: string;
          minutes?: number | null;
          provider?: string;
          route_status?: string;
          to_id?: string;
          to_revision?: string;
        };
        Relationships: [
          {
            foreignKeyName: "transit_time_cache_from_id_fkey";
            columns: ["from_id"];
            isOneToOne: false;
            referencedRelation: "user_locations";
            referencedColumns: ["user_id"];
          },
          {
            foreignKeyName: "transit_time_cache_to_id_fkey";
            columns: ["to_id"];
            isOneToOne: false;
            referencedRelation: "user_locations";
            referencedColumns: ["user_id"];
          },
        ];
      };
      user_blocks: {
        Row: {
          blocked: string;
          blocker: string;
          created_at: string;
        };
        ComputedFields: never;
        Insert: {
          blocked: string;
          blocker: string;
          created_at?: string;
        };
        Update: {
          blocked?: string;
          blocker?: string;
          created_at?: string;
        };
        Relationships: [
          {
            foreignKeyName: "user_blocks_blocked_fkey";
            columns: ["blocked"];
            isOneToOne: false;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
          {
            foreignKeyName: "user_blocks_blocker_fkey";
            columns: ["blocker"];
            isOneToOne: false;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
      user_interests: {
        Row: {
          interest_id: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          interest_id: string;
          user_id: string;
        };
        Update: {
          interest_id?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "user_interests_interest_id_fkey";
            columns: ["interest_id"];
            isOneToOne: false;
            referencedRelation: "interests";
            referencedColumns: ["id"];
          },
          {
            foreignKeyName: "user_interests_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: false;
            referencedRelation: "profiles";
            referencedColumns: ["user_id"];
          },
        ];
      };
      user_locations: {
        Row: {
          point: unknown;
          region: string;
          revision: string;
          user_id: string;
        };
        ComputedFields: never;
        Insert: {
          point?: unknown;
          region: string;
          revision?: string;
          user_id: string;
        };
        Update: {
          point?: unknown;
          region?: string;
          revision?: string;
          user_id?: string;
        };
        Relationships: [
          {
            foreignKeyName: "user_locations_user_id_fkey";
            columns: ["user_id"];
            isOneToOne: true;
            referencedRelation: "private_user_data";
            referencedColumns: ["user_id"];
          },
        ];
      };
    };
    Views: {
      [_ in never]: never;
    };
    Functions: {
      activity_card_facts: { Args: { ids: string[] }; Returns: Json };
      activity_connections: { Args: { action: string; body?: Json }; Returns: Json };
      activity_demand: { Args: { action: string; body?: Json }; Returns: Json };
      activity_list_context: {
        Args: { group_ids: string[]; program_ids: string[] };
        Returns: Json;
      };
      app_command: { Args: { action: string; body?: Json }; Returns: Json };
      app_query: { Args: { action: string; body?: Json }; Returns: Json };
      can_draft_experience: { Args: Record<PropertyKey, never>; Returns: boolean };
      can_read_experience_photo: { Args: { object_name: string }; Returns: boolean };
      can_read_friend_group_photo: { Args: { object_name: string }; Returns: boolean };
      can_read_group_chat: { Args: { gid: string }; Returns: boolean };
      can_read_group_message: { Args: { gid: string; sender: string }; Returns: boolean };
      can_read_group_message_at: {
        Args: { gid: string; sender: string; sent_at: string };
        Returns: boolean;
      };
      can_read_meeting_revision: { Args: { mid: string }; Returns: boolean };
      can_read_profile: { Args: { uid: string }; Returns: boolean };
      can_read_v16_moment_message: { Args: { wanted_message: string }; Returns: boolean };
      claim_content_jobs: { Args: Record<PropertyKey, never>; Returns: Json };
      claim_kakao_routes: { Args: { uid?: string }; Returns: Json };
      claim_push: { Args: Record<PropertyKey, never>; Returns: Json };
      claim_routes: { Args: { uid: string }; Returns: Json };
      community_activity_summary: { Args: { group_id: string }; Returns: Json };
      community_quality: { Args: { ids: string[] }; Returns: Json };
      contact_privacy: { Args: { action: string; body?: Json }; Returns: Json };
      content_operation: { Args: { action: string; body?: Json }; Returns: Json };
      content_operation_item: { Args: { activity_id: string }; Returns: Json };
      content_operation_write: { Args: { action: string; body?: Json }; Returns: Json };
      discovery_preferences: { Args: { action: string; body?: Json }; Returns: Json };
      discovery_preview: { Args: { action: string; body?: Json }; Returns: Json };
      experience_catalog: { Args: { action: string; body?: Json }; Returns: Json };
      experience_catalog_write: { Args: { action: string; body?: Json }; Returns: Json };
      experience_command: { Args: { action: string; body?: Json }; Returns: Json };
      experience_connections: { Args: { action: string; body?: Json }; Returns: Json };
      experience_follow: { Args: { action: string; body?: Json }; Returns: Json };
      experience_partner: { Args: { action: string; body?: Json }; Returns: Json };
      experience_query: { Args: { action: string; body?: Json }; Returns: Json };
      experience_summary: { Args: { cohort_id: string }; Returns: Json };
      finish_content_job: {
        Args: { candidates: Json; failure_code?: string; job_attempt: number; job_id: string };
        Returns: boolean;
      };
      finish_memory_photo_cleanup: { Args: { photos: string[] }; Returns: undefined };
      finish_push: { Args: { batch: Json }; Returns: undefined };
      friend_activity: { Args: { action: string; body?: Json }; Returns: Json };
      friend_commitment: { Args: { action: string; body?: Json }; Returns: Json };
      friend_group: { Args: { action: string; body?: Json }; Returns: Json };
      friend_group_conversation: { Args: { action: string; body?: Json }; Returns: Json };
      friend_points: { Args: { action: string; body?: Json }; Returns: Json };
      friend_program: { Args: { action: string; body?: Json }; Returns: Json };
      group_experience_read: { Args: { action: string; body?: Json }; Returns: Json };
      group_experience_write: { Args: { action: string; body?: Json }; Returns: Json };
      group_journey_lightning: { Args: { mid: string; share?: boolean }; Returns: boolean };
      group_messages_page: { Args: { body: Json }; Returns: Json };
      group_moments: { Args: { action: string; body?: Json }; Returns: Json };
      group_notification_preferences: { Args: { action: string; body?: Json }; Returns: Json };
      group_preflight: { Args: { body: Json }; Returns: Json };
      group_recruitment: { Args: { action: string; body?: Json }; Returns: Json };
      group_recruitment_before_pilot: { Args: { action: string; body?: Json }; Returns: Json };
      guard_v16_group_push: { Args: { batch: Json }; Returns: Json };
      intent_catalog: { Args: { action: string; body?: Json }; Returns: Json };
      interest_catalog_v1: { Args: Record<PropertyKey, never>; Returns: Json };
      interest_popularity_v1: { Args: Record<PropertyKey, never>; Returns: Json };
      invite_readiness: { Args: { action: string; body?: Json }; Returns: Json };
      joint_experience: { Args: { action: string; body?: Json }; Returns: Json };
      kakao_route_current: {
        Args: { a: string; ar: string; b: string; br: string; lease_id: string };
        Returns: boolean;
      };
      lightning_read: { Args: { action: string; body?: Json }; Returns: Json };
      lightning_write: { Args: { action: string; body?: Json }; Returns: Json };
      manage_memory_photo: {
        Args: { actor: string; consent?: boolean; mid: string; operation: string; photo: string };
        Returns: Json;
      };
      my_activity_facts: { Args: { action: string; body?: Json }; Returns: Json };
      native_onboarding_v1: { Args: { action: string; body?: Json }; Returns: Json };
      native_push_destination: { Args: { event: string }; Returns: Json };
      native_team_v1: { Args: { action: string; body?: Json }; Returns: Json };
      partner_business: { Args: { action: string; body?: Json }; Returns: Json };
      pending_memory_photo_cleanup: { Args: Record<PropertyKey, never>; Returns: string[] };
      pilot_access: { Args: { action: string; body?: Json }; Returns: Json };
      pilot_ai_reserve: {
        Args: { all_day: number; all_minute: number; user_day: number; user_minute: number };
        Returns: number;
      };
      pilot_apple_event: {
        Args: { event_id: string; kind: string; occurred_at: string; subject: string };
        Returns: undefined;
      };
      pilot_face_preview_for: { Args: { actor: string; target: string }; Returns: Json };
      pilot_face_review: {
        Args: { action: string; photo?: string; target?: string };
        Returns: Json;
      };
      pilot_health: { Args: { action?: string; worker?: string }; Returns: Json };
      pilot_identity: {
        Args: { actor: string; attempt?: string; operation: string; proof?: Json };
        Returns: Json;
      };
      pilot_operations: { Args: { action: string; body?: Json }; Returns: Json };
      pilot_payment_begin: {
        Args: {
          pg_channel: string;
          pg_mode: string;
          pg_store: string;
          pid: string;
          v: number;
          who: string;
        };
        Returns: string;
      };
      pilot_payment_cancel_ready: {
        Args: { payment: string; worker_lease: string };
        Returns: boolean;
      };
      pilot_payment_claim: { Args: Record<PropertyKey, never>; Returns: Json };
      pilot_payment_finish: { Args: { payment: string; worker_lease: string }; Returns: undefined };
      pilot_payment_lookup: { Args: { payment: string; who?: string }; Returns: Json };
      pilot_payment_observe: {
        Args: {
          payment: string;
          pg_at: string;
          pg_paid: string;
          pg_state: string;
          pg_transaction: string;
        };
        Returns: string;
      };
      pilot_photo_retention: { Args: Record<PropertyKey, never>; Returns: Json };
      pilot_profile_photo: {
        Args: { actor: string; object_name?: string; operation: string };
        Returns: Json;
      };
      pilot_profile_photo_readable: { Args: { object_name: string }; Returns: boolean };
      product_observation: { Args: { action: string; body?: Json }; Returns: Json };
      profile_media: { Args: { person: string }; Returns: Json };
      profile_thumbnail_readable: { Args: { object_name: string }; Returns: boolean };
      program_exchange: { Args: { action: string; body?: Json }; Returns: Json };
      push_authorize_deliveries: { Args: { batch: Json }; Returns: Json };
      push_claim_receipts: { Args: { batch_limit: number }; Returns: Json };
      push_claim_retries: { Args: { batch_limit: number }; Returns: Json };
      push_delivery_metrics: { Args: Record<PropertyKey, never>; Returns: Json };
      push_destination: { Args: { event: string }; Returns: string };
      push_materialize_deliveries: { Args: { batch: Json }; Returns: Json };
      push_preview_preference: { Args: Record<PropertyKey, never>; Returns: boolean };
      push_record_receipts: { Args: { batch: Json }; Returns: undefined };
      push_record_tickets: { Args: { batch: Json }; Returns: undefined };
      reconcile_apns_installation: {
        Args: {
          account?: string;
          device_token?: string;
          environment?: string;
          revision: number;
          secret: string;
          version?: string;
        };
        Returns: Json;
      };
      reconcile_push_installation: {
        Args: {
          account?: string;
          device_platform?: string;
          expo_token?: string;
          revision: number;
          secret: string;
          version?: string;
        };
        Returns: Json;
      };
      record_face: {
        Args: { photo: string; ref: string; source: string; uid: string };
        Returns: undefined;
      };
      record_face_before_pilot: {
        Args: { photo: string; ref: string; source: string; uid: string };
        Returns: undefined;
      };
      record_identity: {
        Args: { birthday: string; provider: string; ref: string; uid: string };
        Returns: undefined;
      };
      record_identity_before_pilot: {
        Args: { birthday: string; provider: string; ref: string; uid: string };
        Returns: undefined;
      };
      situation_home: { Args: { action: string; body?: Json }; Returns: Json };
      social_pods: { Args: { action: string; body?: Json }; Returns: Json };
      social_profile: { Args: { action: string; body?: Json }; Returns: Json };
      social_story: { Args: { action: string; body?: Json }; Returns: Json };
      socialing: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_activity_credit: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_benefits: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_feedback: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_hold: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_invite_preview: { Args: { invite: string }; Returns: Json };
      socialing_missions: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_partner_chat: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_photo: {
        Args: { actor: string; consent?: boolean; mid: string; operation: string; photo: string };
        Returns: Json;
      };
      socialing_pilot_metrics: { Args: { body: Json }; Returns: Json };
      socialing_plan: { Args: { action: string; body?: Json }; Returns: Json };
      socialing_shares: { Args: { action: string; body?: Json }; Returns: Json };
      store_kakao_route: {
        Args: {
          a: string;
          ar: string;
          b: string;
          br: string;
          lease_id: string;
          outcome: string;
          travel_minutes: number;
        };
        Returns: boolean;
      };
      transit_consent: { Args: { action: string; body?: Json }; Returns: Json };
      universal_intent: { Args: { action: string; body?: Json }; Returns: Json };
      v15_album_photo: {
        Args: {
          actor: string;
          appointment: string;
          consent: boolean;
          mid: string;
          operation: string;
          photo: string;
        };
        Returns: Json;
      };
      v15_pilot_metrics: { Args: { body: Json }; Returns: Json };
      v15_team_invite_preview: { Args: { invite: string }; Returns: Json };
      v15_team_onboarding: { Args: { action: string; body?: Json }; Returns: Json };
      v16_departure_summary: { Args: { first_month: string; last_month: string }; Returns: Json };
      v16_moment_media: {
        Args: {
          actor: string;
          digest?: string;
          mission_id?: string;
          note?: string;
          operation: string;
          wanted_id: string;
          wanted_room: string;
        };
        Returns: Json;
      };
      v16_pilot_metrics: { Args: { body: Json }; Returns: Json };
      v5_product_metrics: { Args: { month_start: string }; Returns: Json };
      v7_discovery: { Args: { action: string; body?: Json }; Returns: Json };
      v7_market: { Args: { action: string; body?: Json }; Returns: Json };
      v7_market_metrics: { Args: { month_start: string }; Returns: Json };
      v7_proposal: { Args: { action: string; body?: Json }; Returns: Json };
      v7_relationship: { Args: { action: string; body?: Json }; Returns: Json };
      v82_people: { Args: { action: string; body?: Json }; Returns: Json };
    };
    Enums: {
      [_ in never]: never;
    };
    CompositeTypes: {
      [_ in never]: never;
    };
  };
};

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">;

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">];

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R;
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] & DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R;
      }
      ? R
      : never
    : never;

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I;
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I;
      }
      ? I
      : never
    : never;

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends (DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never) = never,
> = DefaultSchemaTableNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U;
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U;
      }
      ? U
      : never
    : never;

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends (DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never) = never,
> = DefaultSchemaEnumNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never;

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends (PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals;
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never) = never,
> = PublicCompositeTypeNameOrOptions extends { schema: keyof DatabaseWithoutInternals }
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never;

export const Constants = {
  public: {
    Enums: {},
  },
} as const;
