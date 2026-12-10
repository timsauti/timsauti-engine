-- Notes now live in the private vault (training/content) and are loaded by the database workflow.
update public.training_sessions set title = 'Customer Care and Conflict Resolution',
  summary = 'A one day training on serving farmers and colleagues with respect, handling complaints and resolving conflict calmly.'
  where slug = 'kebirigo-customer-care';
