CREATE OR REPLACE FUNCTION public.support_topic(p_topic text, p_order uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_uid uuid := auth.uid(); v_t uuid; v_role user_role; h text; v_label text; v_auto text; v_bal numeric; v_num bigint; v_vs text; v_open boolean;
  v_ord uuid; o orders%rowtype; g gift_cards%rowtype; rf refunds%rowtype;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if p_topic not in ('order','payment','bug','gift','account','wallet','verify','refund','other') then raise exception 'invalid topic'; end if;
  select role into v_role from profiles where id = v_uid;
  select nullif(trim(confirm_hours), '') into h from platform_settings where id = 1;
  if p_topic = 'order' then
    select number into v_num from orders where id = p_order and customer_id = v_uid;
    if v_num is null then raise exception 'order not found'; end if;
    v_label := 'استفسار عن حالة الطلب #' || v_num; v_auto := public._order_status_text(p_order); v_ord := p_order;
  elsif p_topic = 'payment' then
    v_label := 'مشكلة في الدفع';
    select * into o from orders where customer_id = v_uid and payment_status in ('awaiting_payment','under_review','rejected') order by created_at desc limit 1;
    if o.id is not null then
      v_ord := o.id;
      v_auto := case o.payment_status::text
        when 'under_review' then 'دفعة طلبك #' || o.number || ' برقم العملية ' || coalesce(o.payment_ref, '—') || ' وصلتنا ونراجعها الآن' || coalesce(' · نؤكد الدفعات ' || h, '') || '. لا داعي للدفع مرة أخرى.'
        when 'rejected' then 'لم نجد دفعة طلبك #' || o.number || ' في محفظة Hook. إن كنت حوّلت المبلغ فأرسل هنا رقم العملية وصورة الإيصال، ونراجعها فوراً.'
        else 'طلبك #' || o.number || ' بانتظار الدفع: حوّل المبلغ عبر جوال باي، ثم أدخل رقم العملية في صفحة الطلب.' end;
    else
      select * into g from gift_cards where buyer_id = v_uid and status in ('awaiting_payment','under_review','rejected') order by created_at desc limit 1;
      if g.id is not null then
        v_auto := 'بطاقة الهدية #' || g.number || ': ' || case g.status
          when 'under_review' then 'وصلتنا دفعتها ونراجعها الآن' || coalesce(' · نؤكد الدفعات ' || h, '') || '.'
          when 'rejected' then 'لم نجد دفعتها. إن كنت حوّلت المبلغ فأرسل هنا رقم العملية وصورة الإيصال.'
          else 'بانتظار الدفع. أكمل الدفع من «بطاقات الهدايا».' end;
      else
        v_auto := 'لا توجد دفعة معلّقة على حسابك. نراجع كل دفعة يدوياً' || coalesce(' · نؤكد الدفعات ' || h, '') || '. إن حوّلت مبلغاً ولم يظهر، أرسل هنا رقم العملية وصورة الإيصال.';
      end if;
    end if;
  elsif p_topic = 'bug' then
    v_label := 'خطأ في التطبيق'; v_auto := 'شكراً لك. اكتب ما حدث وفي أي شاشة، وأرفق لقطة شاشة إن أمكن، ونصلحه بأسرع وقت.';
  elsif p_topic = 'gift' then
    v_label := 'بطاقة هدية';
    v_bal := coalesce((select available from wallets where profile_id = v_uid and party = 'customer'), 0);
    select * into g from gift_cards where buyer_id = v_uid order by created_at desc limit 1;
    v_auto := 'رصيدك في Hook الآن ' || public._money(v_bal) || ' ₪.' || case when g.id is null then ' لم تشترِ بطاقات بعد، وتجدها في «حسابي ← بطاقات الهدايا».'
      else ' آخر بطاقة اشتريتها (#' || g.number || ') ' || case g.status
        when 'awaiting_payment' then 'بانتظار الدفع.' when 'under_review' then 'نراجع دفعتها الآن' || coalesce(' · نؤكد الدفعات ' || h, '') || '.'
        when 'active' then 'جاهزة: أرسل كودها لصديقك من «بطاقات الهدايا».' when 'redeemed' then 'استُخدمت.'
        else 'لم نجد دفعتها. أرسل هنا رقم العملية وصورة الإيصال.' end end;
  elsif p_topic = 'refund' then
    v_label := 'استرداد مبلغ';
    select * into rf from refunds where customer_id = v_uid order by created_at desc limit 1;
    if rf.id is null then
      v_auto := 'لا يوجد استرداد على حسابك. إن نقص منتج من طلبك أو وصل تالفاً، اكتب التفاصيل هنا وأرفق صورة.';
    else
      v_ord := rf.order_id;
      select number into v_num from orders where id = rf.order_id;
      v_auto := case rf.status::text
        when 'awaiting_choice' then 'لك ' || public._money(rf.amount) || ' ₪ مستردة من طلب #' || coalesce(v_num::text, '') || ' بانتظار اختيارك: رصيد فوري في Hook أو تحويل إلى جوال باي. اختر من صفحة الطلب.'
        when 'pending' then 'نحوّل لك ' || public._money(rf.amount) || ' ₪ من طلب #' || coalesce(v_num::text, '') || ' إلى جوال باي خلال يوم عمل.'
        else 'أُعيد لك ' || public._money(rf.amount) || ' ₪ من طلب #' || coalesce(v_num::text, '') || ' ' || case when rf.method::text = 'credit' then 'كرصيد في Hook.' else 'إلى جوال باي.' end end;
    end if;
  elsif p_topic = 'account' then
    v_label := 'حسابي'; v_auto := 'لتعديل اسمك أو جوالك: «حسابي ← بياناتي». ولتغيير كلمة المرور: «حسابي ← تغيير كلمة المرور». إن بقيت المشكلة فاكتبها هنا.';
  elsif p_topic = 'wallet' then
    v_label := 'رصيدي والسحب';
    select coalesce(sum(available), 0) into v_bal from wallets where profile_id = v_uid and party in ('merchant','courier');
    v_auto := 'رصيدك المتاح للسحب الآن ' || public._money(v_bal) || ' ₪. يُضاف نصيبك بعد تسليم كل طلب، وتطلب السحب من شاشة الرصيد.';
  elsif p_topic = 'verify' then
    v_label := 'التوثيق';
    if v_role = 'merchant' then
      select verify_status::text, is_open into v_vs, v_open from stores where owner_id = v_uid order by created_at limit 1;
      v_auto := case v_vs
        when 'verified' then 'متجرك موثّق' || case when v_open then '، والشراء منه متاح للزبائن.' else '، لكنه مغلق الآن فلا يستطيع الزبائن الشراء منه. افتحه من لوحة المتجر.' end
        when 'rejected' then 'لم يُقبل التوثيق. أعد رفع صور واضحة للسجل التجاري والهوية من «تعديل المتجر».'
        else 'متجرك بانتظار التوثيق. تأكد من رفع صورة السجل التجاري والهوية من «تعديل المتجر»، ونخبرك فور توثيقه.' end;
    elsif v_role = 'courier' then
      select verify_status::text into v_vs from couriers where profile_id = v_uid;
      v_auto := case v_vs
        when 'verified' then 'حسابك كسائق موثّق، وتظهر لك طلبات مناطقك عندما تكون متاحاً.'
        when 'rejected' then 'لم يُقبل توثيقك. أعد رفع صورة واضحة للهوية وصورتك الشخصية من «انضم كسائق».'
        else 'حسابك كسائق بانتظار التوثيق. أكمل بياناتك وصورك من «انضم كسائق»، ونخبرك فور التوثيق.' end;
    else v_auto := 'التوثيق للتجار والسائقين. اكتب سؤالك هنا.'; end if;
  else
    v_label := 'سؤال آخر'; v_auto := null;
  end if;
  v_t := public._support_thread_for(v_uid);
  update support_threads set topic = p_topic, order_id = coalesce(v_ord, order_id) where id = v_t;
  insert into support_messages(thread_id, sender_id, from_admin, kind, body) values (v_t, v_uid, false, 'quick', v_label);
  if v_auto is not null then
    insert into support_messages(thread_id, sender_id, from_admin, kind, body) values (v_t, null, true, 'auto', v_auto);
  end if;
end $function$;
