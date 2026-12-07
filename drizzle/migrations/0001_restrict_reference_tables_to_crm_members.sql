ALTER POLICY "Everyone can view options" ON public.diagnostic_question_options
  USING ((SELECT public.is_crm_member((SELECT auth.uid()))));

ALTER POLICY "Everyone can view fairs" ON public.feiras
  USING ((SELECT public.is_crm_member((SELECT auth.uid()))));

ALTER POLICY "Everyone can view products" ON public.products
  USING ((SELECT public.is_crm_member((SELECT auth.uid()))));

ALTER POLICY "Everyone can view loss reasons" ON public.loss_reasons
  USING ((SELECT public.is_crm_member((SELECT auth.uid()))));